# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require_relative "flash1214-benchmark-evidence"

class Flash1214BenchmarkEvidenceTest < Minitest::Test
  def fixture
    Dir.mktmpdir("flash1214-benchmark-evidence-test-", "/tmp") do |root|
      run = File.join(root, "run")
      home = File.join(root, "evidence")
      FileUtils.mkdir_p(run)
      yield run, home, File.join(root, "receipt.json")
    end
  end

  def test_retains_exact_extra_paths_without_sources_or_binaries
    fixture do |run, home, receipt|
      Flash1214BenchmarkEvidence::EXTRA_PATHS.each do |relative|
        path = File.join(run, "benchmark-campaign", relative)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, "fixture #{relative}\n")
      end
      File.write(File.join(run, "result.yaml"), "status: passed\n")
      File.write(File.join(run, "cholesky"), "binary fixture")
      File.write(File.join(run, "benchmark-campaign/unlisted.txt"), "reproducible")
      FileUtils.mkdir_p(File.join(run, "source"))
      File.write(File.join(run, "source/ignored.log"), "source")
      report = Flash1214BenchmarkEvidence.retain(run: run, destination: home, receipt: receipt)
      assert_equal 7, report.fetch("extra_campaign_files").size
      assert_equal "status: passed\n", File.read(File.join(home, "result.yaml"))
      report.fetch("extra_campaign_files").each do |relative, record|
        assert_equal record.fetch("sha256"), Digest::SHA256.file(File.join(home, relative)).hexdigest
      end
      refute File.exist?(File.join(home, "cholesky"))
      refute File.exist?(File.join(home, "source"))
      refute File.exist?(File.join(home, "benchmark-campaign/unlisted.txt"))
      assert_equal report, JSON.parse(File.read(receipt))
    end
  end

  def test_rejects_symlinked_named_extra
    fixture do |run, home, receipt|
      FileUtils.mkdir_p(File.join(run, "benchmark-campaign"))
      File.write(File.join(run, "target"), "fixture")
      File.symlink(File.join(run, "target"), File.join(run, "benchmark-campaign/canary-ids.txt"))
      assert_raises(RuntimeError) { Flash1214BenchmarkEvidence.retain(run: run, destination: home, receipt: receipt) }
    end
  end

  def test_repeated_copy_preserves_identical_read_only_extras
    fixture do |run, home, receipt|
      FileUtils.mkdir_p(File.join(run, "benchmark-campaign"))
      source = File.join(run, "benchmark-campaign/canary-ids.txt")
      File.write(source, "canary\n")
      File.chmod(0444, source)
      first = Flash1214BenchmarkEvidence.retain(run: run, destination: home, receipt: receipt)
      target = File.join(home, "benchmark-campaign/canary-ids.txt")
      assert_equal 0444, File.stat(target).mode & 0777
      assert_equal first, Flash1214BenchmarkEvidence.retain(run: run, destination: home, receipt: receipt)
      assert_equal 0444, File.stat(target).mode & 0777
    end
  end

  def test_existing_different_extra_is_not_overwritten
    fixture do |run, home, receipt|
      [run, home].each { |root| FileUtils.mkdir_p(File.join(root, "benchmark-campaign")) }
      File.write(File.join(run, "benchmark-campaign/canary-ids.txt"), "new\n")
      target = File.join(home, "benchmark-campaign/canary-ids.txt")
      File.write(target, "old\n")
      assert_raises(RuntimeError) { Flash1214BenchmarkEvidence.retain(run: run, destination: home, receipt: receipt) }
      assert_equal "old\n", File.read(target)
    end
  end

  def test_rejects_oversized_named_extra
    fixture do |run, home, receipt|
      FileUtils.mkdir_p(File.join(run, "benchmark-campaign"))
      File.open(File.join(run, "benchmark-campaign/canary-ids.txt"), "w") { |file| file.truncate(16 * 1024 * 1024 + 1) }
      assert_raises(RuntimeError) { Flash1214BenchmarkEvidence.retain(run: run, destination: home, receipt: receipt) }
    end
  end
end
