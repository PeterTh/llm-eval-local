# frozen_string_literal: true

require_relative "artifact_common"
require_relative "batch_verification"
require_relative "shared_corrections"
require_relative "observation_replacements"
require_relative "external_validation_overlay"
require_relative "../method/timing-audit/scoring_threshold_review"
require_relative "codex_usage_records"

# The release is a view over immutable campaigns, not a second copy of their logs.
class CurrentRelease
  include LocalEvalArtifact
  include BatchVerification
  def initialize(root)
    @root = File.expand_path(root)
    @catalog = JSON.parse(File.read(path("release/catalog.json")))
    @shared = SharedCorrections.new(@root, @catalog.fetch("correction_campaign")) if @catalog["correction_campaign"]
    @replacements = ObservationReplacements.new(self, @catalog.fetch("observation_replacements", []))
    if @catalog["external_validation"]
      configuration = @catalog.fetch("external_validation")
      @external = (configuration.is_a?(Array) ? ExternalValidationOverlays : ExternalValidationOverlay).new(self, configuration)
    end
  end

  def path(relative)
    raise "unsafe release path #{relative}" if Pathname.new(relative).absolute? || relative.split("/").include?("..")
    File.join(@root, relative)
  end

  def self.id(row)
    "#{row.fetch('benchmark')}_#{row.fetch('model')}_#{row.fetch('par_type')}_r#{row.fetch('run')}"
  end

  def self.score(row, cell)
    base = Integer(row.fetch("validation_status"))
    return base unless row["benchmark_success"] == "true"
    time = Float(row.fetch("benchmark_median_time"))
    base + if time == cell.fetch("fastest") then 5
           elsif time <= cell.fetch("top") then 4
           elsif time <= cell.fetch("great") then 3
           elsif time <= cell.fetch("good") then 2
           else 1 end
  end

  def load_records(pattern)
    files = Dir.glob(path(pattern)).sort
    raise "empty record selection #{pattern}" if files.empty?
    files.flat_map { |file| LocalEvalArtifact.read_jsonl(file) }.to_h do |record|
      [record.fetch("id"), record]
    end.tap do |map|
      count = files.sum { |file| File.foreach(file).count }
      raise "duplicate record IDs in #{pattern}" unless count == map.size
    end
  end

  def groups(rows)
    rows.select { |row| row["benchmark_success"] == "true" }
        .group_by { |row| "#{row.fetch('benchmark')}/#{row.fetch('par_type')}" }
        .sort.to_h.transform_values do |entries|
      entries.map do |row|
        { "id" => self.class.id(row), "median_time" => Float(row.fetch("benchmark_median_time")),
          "times" => row.fetch("benchmark_times").split(";").map { |v| Float(v) } }
      end.sort_by { |entry| [entry.fetch("median_time"), entry.fetch("id")] }
    end
  end

  def build
    @shared&.verify!(@catalog, method(:load_records))
    @replacements.verify!
    inputs = {}
    headers = []
    campaigns = @catalog.fetch("campaigns")
    benchmarks = {}
    sources = {}
    rows = campaigns.flat_map do |campaign|
      relative = campaign.fetch("aggregate_csv")
      inputs[relative] = sha256(path(relative))
      inputs[campaign.fetch("exact_codex_usage")] = sha256(path(campaign.fetch("exact_codex_usage"))) if campaign["exact_codex_usage"]
      inputs[campaign.fetch("context_token_usage")] = sha256(path(campaign.fetch("context_token_usage"))) if campaign["context_token_usage"]
      inputs[campaign.fetch("opencode_context_usage")] = sha256(path(campaign.fetch("opencode_context_usage"))) if campaign["opencode_context_usage"]
      table = CSV.read(path(relative), headers: true)
      headers |= table.headers
      validations = load_records(campaign.fetch("validation_records"))
      original_validations = validations.dup
      corrections = {}
      if campaign["corrected_validation_records"]
        corrections = load_records(campaign.fetch("corrected_validation_records"))
        raise "correction outside validation campaign" unless (corrections.keys - validations.keys).empty?
        validations.merge!(corrections)
      end
      records = load_records(campaign.fetch("benchmark_records"))
      verify_batch(campaign, original_validations, corrections, records) if campaign.fetch("validation_format") == "batch"
      native = table.map(&:to_h)
      normalize_codex_tree_outcomes!(campaign, native)
      @shared&.apply!(validations, records, native)
      @replacements.apply!(campaign, validations, records, native)
      headers |= native.flat_map(&:keys)
      raise "overlapping campaign benchmark IDs" unless (benchmarks.keys & records.keys).empty?
      benchmarks.merge!(records)
      raise "aggregate/validation IDs differ" unless table.map { |r| self.class.id(r) }.sort == validations.keys.sort
      config = LocalEvalArtifact.load_yaml(path(campaign.fetch("benchmark_config")))
      config_digest = sha256(path(campaign.fetch("benchmark_config")))
      native.each do |row|
        id = self.class.id(row)
        validation = validations.fetch(id)
        stages = validation["stages"] || validation.fetch("metadata").fetch("stages")
        passed = LocalEvalArtifact::VALIDATION_STAGES.take_while { |stage| stages[stage] == true }.size
        raise "validation score mismatch #{id}" unless passed == Integer(row.fetch("validation_status"))
        record = records[id]
        raise "benchmark eligibility mismatch #{id}" unless (passed == 5) == !record.nil? ||
          (passed == 5 && record.nil? && @external&.excluded_ids(campaign)&.include?(id))
        if record
          current_config = @shared&.benchmarks&.key?(id) ? @shared.historical_config : config
          current_digest = @shared&.benchmarks&.key?(id) ? @shared.historical_config_digest : config_digest
          current_config, current_digest = @replacements.configuration(id) || [current_config, current_digest]
          raise "benchmark success mismatch #{id}" unless record.fetch("success").to_s == row["benchmark_success"]
          raise "timing-fix mismatch #{id}" unless record.fetch("timing_fixed").to_s == row["timing_fixed"]
          raise "configuration mismatch #{id}" unless record.fetch("configuration_sha256") == row["benchmark_config_sha256"]
          raise "configuration digest mismatch #{id}" unless record.fetch("configuration_sha256") == current_digest
          cell = current_config.fetch("cells").fetch(row.fetch("par_type")).fetch(row.fetch("benchmark"))
          raise "measurement arguments differ #{id}" unless record.fetch("args") == cell.fetch("args")
          raise "measurement timeout differs #{id}" unless record.fetch("timeout_seconds") == cell.fetch("timeout_seconds")
          if record.fetch("success")
            executions = record.fetch("executions")
            raise "incomplete executions #{id}" unless executions.size == 6 && executions.all? { |execution| execution.fetch("success") && !execution.fetch("timed_out") }
            times = record.fetch("metrics").map { |metric| metric.fetch("time") }
            raise "invalid times #{id}" unless times.size == 5 && times.all? { |t| t.is_a?(Numeric) && t.positive? && t.finite? }
            raise "measurement vector mismatch #{id}" unless times == row.fetch("benchmark_times").split(";").map { |v| Float(v) }
            raise "median mismatch #{id}" unless times.sort[2] == Float(row.fetch("benchmark_median_time"))
          end
        end
        # Source paths in the release are repository relative; raw campaign records retain native paths.
        row["source_path"] = "#{row.fetch('source_batch')}/#{id}"
        sources[id] = row["timing_fixed"] == "true" ? row.fetch("corrected_source_commit") :
          (validation["source_commit"] || validation.dig("source", "commit") || campaign.fetch("source_commit"))
      end
      native
    end
    apply_codex_usage!(rows, headers, inputs)
    @external&.apply!(rows, benchmarks, sources, headers, inputs)
    ids = rows.map { |row| self.class.id(row) }
    raise "overlapping campaign IDs" unless ids.uniq.size == ids.size
    rows.sort_by! { |row| self.class.id(row) }
    expected = @catalog.fetch("expected")
    actual = {
      "runs" => rows.size, "models" => rows.map { |r| r.fetch("model") }.uniq.size,
      "benchmarked" => benchmarks.size, "successful" => benchmarks.values.count { |r| r.fetch("success") },
      "timing_fixed" => rows.count { |r| r["timing_fixed"] == "true" }
    }
    raise "release count mismatch #{actual.inspect}" unless actual == expected
    raise "unbalanced model/cell repetitions" unless rows.group_by { |r| [r["model"], r["benchmark"], r["par_type"]] }.values.all? { |rs| rs.map { |r| r["run"] }.sort == %w[1 2 3 4 5] }
    baseline = LocalEvalArtifact.load_yaml(path(campaigns.first.fetch("benchmark_config")))
    campaigns.drop(1).each do |campaign|
      config = LocalEvalArtifact.load_yaml(path(campaign.fetch("benchmark_config")))
      baseline.fetch("cells").each do |backend, cells|
        cells.each do |benchmark, old|
          current = config.fetch("cells").fetch(backend).fetch(benchmark)
          %w[args timeout_seconds].each { |field| raise "calibration changed #{benchmark}/#{backend}" unless old.fetch(field) == current.fetch(field) }
        end
      end
    end
    grouped = groups(rows)
    reviewer = ScoringThresholdReview.new(run_dir: @root)
    cells = grouped.transform_values { |entries| reviewer.send(:review_cell, entries) }
    # Regression gate: the same scoring formula must reproduce every historic score.
    old_rows = CSV.read(path("data/scoring/scored_results.csv"), headers: true)
    old_cells = LocalEvalArtifact.load_yaml(path("data/scoring/local_scoring_threshold_review.yaml")).fetch("cells")
    old_rows.each do |row|
      raise "historical score regression #{self.class.id(row)}" unless self.class.score(row, old_cells.fetch("#{row['benchmark']}/#{row['par_type']}")) == Integer(row.fetch("overall_score"))
    end
    headers.delete("overall_score")
    headers << "overall_score"
    scored = CSV.generate do |csv|
      csv << headers
      rows.each do |row|
        row["overall_score"] = self.class.score(row, cells.fetch("#{row['benchmark']}/#{row['par_type']}"))
        csv << headers.map { |header| row[header] }
      end
    end
    thresholds = CSV.generate do |csv|
      csv << %w[bench type top great good reviewed]
      cells.each { |key, c| csv << [*key.split("/"), c["top"], c["great"], c["good"], true] }
    end
    old_by_id = old_rows.to_h { |row| [self.class.id(row), row] }
    changes = CSV.generate do |csv|
      csv << %w[id previous_score current_score reason]
      rows.each do |row|
        id = self.class.id(row)
        old = old_by_id[id]
        next unless old && Integer(old["overall_score"]) != row["overall_score"]
        reason = if @external&.excluded?(id)
          "supplemental external-validation failure; historical measurements retained, excluded from performance comparison"
        elsif @shared&.benchmarks&.key?(id)
          "scoped QT timing-boundary correction and joint distribution rescore"
        else
          "joint distribution rescore; measurements unchanged"
        end
        csv << [id, old["overall_score"], row["overall_score"], reason]
      end
    end
    old_groups = groups(old_rows)
    winners = grouped.map do |key, entries|
      old = old_groups.fetch(key).first
      winner = entries.first
      record = benchmarks.fetch(winner.fetch("id"))
      { "cell" => key, "id" => winner.fetch("id"), "median_ms" => winner.fetch("median_time"),
        "times_ms" => winner.fetch("times"), "args" => record.fetch("args"), "timing_fixed" => record.fetch("timing_fixed"),
        "previous_id" => old.fetch("id"), "previous_median_ms" => old.fetch("median_time"), "previous_times_ms" => old.fetch("times"),
        "previous_over_current" => old.fetch("median_time") / winner.fetch("median_time"),
        "new_winner" => old.fetch("id") != winner.fetch("id") }
    end
    # Pin every input record file and campaign configuration, without copying their contents.
    campaigns.each do |campaign|
      %w[validation_records corrected_validation_records benchmark_records benchmark_config manifest].each do |field|
        next unless campaign[field]
        Dir.glob(path(campaign.fetch(field))).sort.each { |p| inputs[relative_path(@root, p)] = sha256(p) }
      end
    end
    campaigns.select { |c| %w[batch shared].include?(c.fetch("validation_format")) }.each do |campaign|
      # Redundant checksum manifests are checked separately; all their actual inputs are pinned here.
      Dir.glob(path("batches/#{campaign.fetch('id')}/**/*")).sort.select { |p| File.file?(p) && File.basename(p) != "checksums.sha256" }.each { |p| inputs[relative_path(@root, p)] = sha256(p) }
    end
    if @shared
      Dir.glob(path("#{@shared.base}/**/*")).sort.select { |p| File.file?(p) && File.basename(p) != "checksums.sha256" }.each { |p| inputs[relative_path(@root, p)] = sha256(p) }
    end
    %w[release/catalog.json tools/current_release.rb tools/batch_verification.rb tools/opencode_catalog.rb tools/shared_corrections.rb tools/observation_replacements.rb tools/codex_usage_records.rb method/timing-audit/scoring_threshold_review.rb method/codex-usage/codex_usage.rb method/codex-usage/codex_tree_usage.rb data/scoring/scored_results.csv data/scoring/local_scoring_threshold_review.yaml].each { |p| inputs[p] = sha256(path(p)) }
    metadata = {
      "schema_version" => 1, "generated_at" => @catalog.fetch("generated_at"), "counts" => actual,
      "scored_csv_sha256" => Digest::SHA256.hexdigest(scored), "thresholds_sha256" => Digest::SHA256.hexdigest(thresholds),
      "inputs" => inputs.sort.to_h, "measurement_reruns" => @shared ? @shared.benchmarks.size : 0,
      "method" => "Unchanged historic log-natural-break review and 0-10 scoring, applied jointly to all campaigns."
    }
    {
      "release/scored_results.csv" => scored,
      "release/local_scoring_thresholds.csv" => thresholds,
      "release/local_scoring_threshold_review.yaml" => YAML.dump({ "schema_version" => 1, "reviewed" => true, "cells" => cells }),
      "release/scoring_metadata.yaml" => YAML.dump(metadata),
      "release/historical_score_changes.csv" => changes,
      "release/winners.json" => JSON.pretty_generate(winners) + "\n"
    }
  end

  # The native aggregate only labels exceptional generation outcomes. Expose a
  # completed root explicitly in the derived release, separately from incomplete
  # child-request accounting. Never infer completion from validation or counters.
  def normalize_codex_tree_outcomes!(campaign, rows)
    return unless campaign["validation_format"] == "batch" && campaign["exact_codex_usage"]
    usage = CodexUsageRecords.load_records(path(campaign.fetch("exact_codex_usage")))
    tree_ids = usage.select { |_, record| record["schema_version"] == 2 }.keys
    return if tree_ids.empty?
    observations = LocalEvalArtifact.read_jsonl(path("#{evidence_base(campaign)}/generation/observations.jsonl"))
    by_id = rows.to_h { |row| [self.class.id(row), row] }
    verify_generation_observations!(campaign, observations, by_id, usage: usage)
    tree_ids.each { |id| by_id.fetch(id)["generation_outcome"] = "completed" }
  end

  # Correct usage metadata only; the archived campaign CSVs and all measurements
  # remain immutable. Every overlay must cover its entire named source batch.
  def apply_codex_usage!(rows, headers, inputs)
    @catalog.fetch("codex_usage_overlays", []).each do |overlay|
      relative = overlay.fetch("path")
      inputs[relative] = sha256(path(relative))
      records = CodexUsageRecords.load_records(path(relative))
      batch = overlay.fetch("batch")
      selected = rows.select { |row| row.fetch("source_batch") == batch }
      unless records.size == overlay.fetch("expected_runs") && records.keys.sort == selected.map { |row| self.class.id(row) }.sort
        raise "Codex usage overlay coverage differs for #{batch}"
      end
      selected.each do |row|
        id = self.class.id(row)
        record = records.fetch(id)
        raise "Codex usage batch differs for #{id}" unless record.fetch("batch") == batch
        unless %w[input_tokens output_tokens cached_tokens].all? { |field| row[field].to_s.empty? } &&
               Float(row.fetch("total_tokens")) == record.fetch("legacy_reported_tokens")
          raise "Codex usage legacy evidence differs for #{id}"
        end
        usage = record.fetch("usage")
        fields = {
          "input_tokens" => usage.fetch("input_tokens"), "cached_tokens" => usage.fetch("cached_input_tokens"),
          "output_tokens" => usage.fetch("output_tokens"), "total_tokens" => usage.fetch("total_tokens"),
          "reasoning_output_tokens" => usage["reasoning_output_tokens"],
          "cache_write_input_tokens" => usage["cache_write_input_tokens"],
          "legacy_reported_tokens" => record.fetch("legacy_reported_tokens"),
          "token_usage_source" => record.fetch("source"), "token_usage_session_id" => record.fetch("session_id")
        }
        fields.each { |field, value| row[field] = value&.to_s }
        headers.replace(headers | fields.keys)
      end
    end
  end

  def run(check: false, require_reviews: false)
    outputs = build
    outputs.each do |relative, content|
      if check
        raise "stale release output #{relative}" unless File.file?(path(relative)) && File.binread(path(relative)) == content
      else
        FileUtils.mkdir_p(File.dirname(path(relative)))
        File.binwrite(path(relative), content)
      end
    end
    if require_reviews
      JSON.parse(outputs.fetch("release/winners.json")).each do |winner|
        note = path("analysis/notes/individual/#{winner.fetch('id')}.md")
        raise "winner review missing #{winner.fetch('id')}" unless File.file?(note)
      end
    end
    puts "Current release #{check ? 'verified' : 'built'}: #{@catalog.fetch('expected').inspect}"
  end
end

if $PROGRAM_NAME == __FILE__
  require "optparse"
  options = { check: false, require_reviews: false }
  root = File.expand_path("..", __dir__)
  OptionParser.new do |parser|
    parser.on("--root=PATH") { |value| root = value }
    parser.on("--check") { options[:check] = true }
    parser.on("--require-reviews") { options[:require_reviews] = true }
  end.parse!
  CurrentRelease.new(root).run(**options)
end
