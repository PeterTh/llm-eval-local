import { Link } from "react-router-dom";

import { PageIntro } from "../components/PageIntro";
import { useDataset } from "../data/context";
import type { ModelMetadata } from "../data/types";
import { useSharedFilterSearch } from "../state/filters";

function formatEntityList(labels: string[]): string {
  if (labels.length === 0) return "none";
  if (labels.length === 1) return labels[0]!;
  if (labels.length === 2) return `${labels[0]!} and ${labels[1]!}`;
  return `${labels.slice(0, -1).join(", ")}, and ${labels.at(-1)}`;
}

function formatGpuInventory(gpus: Array<{ model: string; memoryMiB: number }>): string {
  const groups = new Map<string, { count: number; model: string; memoryMiB: number }>();
  for (const gpu of gpus) {
    const key = `${gpu.model}\u0000${gpu.memoryMiB}`;
    const group = groups.get(key) ?? { count: 0, model: gpu.model, memoryMiB: gpu.memoryMiB };
    group.count += 1;
    groups.set(key, group);
  }
  if (groups.size === 0) return "No GPU recorded";
  return [...groups.values()].map((group) =>
    `${group.count} × ${group.model} (${group.memoryMiB.toLocaleString("en-US")} MiB each)`).join("; ");
}

function modelInvocationTitle(model: ModelMetadata, harnessLabel: string): string {
  if (!model.invocation) return "No invocation metadata recorded";
  const effort = model.invocation.reasoningEffort ? `; reasoning effort ${model.invocation.reasoningEffort}` : "";
  return `${harnessLabel}; invoked model ${model.invocation.invokedModelId}${effort}`;
}

export function MethodologyView() {
  const { manifest } = useDataset();
  const persistentSearch = useSharedFilterSearch();
  const artifactRoot = `${manifest.artifactRepository}/tree/${manifest.artifactCommit}`;
  const artifactBlob = `${manifest.artifactRepository}/blob/${manifest.artifactCommit}`;
  const backendLabels = formatEntityList(manifest.backends.map((backend) => backend.label));
  const harnesses = manifest.methodology.harnesses.map((harness) => ({
    ...harness,
    models: manifest.models.filter((model) => model.invocation?.harnessId === harness.id),
  }));
  const modelsWithoutHarness = manifest.models.filter((model) => !model.invocation);
  const system = manifest.methodology.executionSystem;
  const backendLabel = new Map(manifest.backends.map((backend) => [backend.id, backend.label]));
  const experiment = manifest.methodology.experimentScript;
  const experimentUrl = `${experiment.repository}/blob/${experiment.commit}/${experiment.path.split("/").map(encodeURIComponent).join("/")}`;

  return (
    <main id="main-content" className="page-shell methodology-page">
      <PageIntro
        eyebrow="Study design"
        title="Background & Methodology"
        description={<>
          The goal of this study is to quantify the performance and efficiency of LLMs in generating parallel C++ programs from sequential sources.
          This page provides a summary of the program generation, validation, performance measurement, scoring, cost estimation, and generation-time measurements represented by this dataset snapshot.
          For more background information, refer to the paper and the <Link to={{ pathname: "/cite", search: persistentSearch, hash: "#presentations" }}>presentation slides</Link>.
        </>}
        aside={(
          <div className="metric-strip" aria-label="Dataset design summary">
            <div><strong>{manifest.counts.runs.toLocaleString()}</strong><span>runs</span></div>
            <div><strong>5</strong><span>validation stages</span></div>
            <div><strong>{manifest.scoreScale.minimum}–{manifest.scoreScale.maximum}</strong><span>score range</span></div>
          </div>
        )}
      />

      <div className="methodology-layout">
        <div className="methodology-main">
          <section className="methodology-section" aria-labelledby="method-unit">
            <p className="eyebrow">Experimental unit</p>
            <h2 id="method-unit">LLM-generated parallel programs</h2>
            <p>
              Each record represents one LLM-agent invocation for a given model on a sequential benchmark application,
              with a requested parallelization backend. The same concise prompt template is adapted
              to the benchmark and backend but not otherwise varied between models. The agent harness varies by model
              as recorded below. Each invocation starts from
              the sequential source in an isolated user environment; the resulting program and invocation metadata
              are retained for later evaluation.
            </p>
            <p>
              The current snapshot contains {manifest.counts.runs.toLocaleString()} records across {manifest.counts.models} model/effort/harness profiles,
              {` ${manifest.counts.benchmarks} benchmarks, and ${manifest.counts.backends} backends: ${backendLabels}.`}
              {" "}For each model, benchmark, and backend combination, five independent agent invocations were performed
              to characterize result variability under otherwise identical experimental conditions.
            </p>
          </section>

          <section className="methodology-section" aria-labelledby="method-harnesses">
            <p className="eyebrow">Program generation</p>
            <h2 id="method-harnesses">Agent harnesses</h2>
            <p>
              The assigned harness and invoked provider model are recorded per profile below. Explicit reasoning
              levels are retained in the model metadata. Command templates
              and the additional parameters, including profile-specific exceptions, are shown for each harness.
              Effort names are model-specific: DeepSeek High is the middle option among low, high and max.
            </p>
            <div className="harness-list">
              {harnesses.map((harness) => (
                <article key={harness.id} className="harness-record">
                  <header>
                    <h3>{harness.label}</h3>
                    <span>{harness.models.length} {harness.models.length === 1 ? "model" : "models"}</span>
                  </header>
                  <code>{harness.commandTemplate}</code>
                  <p className="harness-models">
                    {harness.models.map((model) => (
                      <span key={model.id} title={modelInvocationTitle(model, harness.label)}>{model.label}</span>
                    ))}
                  </p>
                  {harness.parameterNotes && <p>{harness.parameterNotes}</p>}
                  <details className="harness-parameters">
                    <summary>Exact harness parameters</summary>
                    {harness.parameters.length > 0
                      ? <code>{harness.parameters.join(" ")}</code>
                      : <p>No additional harness parameters were passed.</p>}
                  </details>
                </article>
              ))}
              {modelsWithoutHarness.length > 0 && (
                <p className="method-note">
                  No harness metadata is recorded for {formatEntityList(modelsWithoutHarness.map((model) => model.label))}.
                </p>
              )}
            </div>
            <p>
              Per-run transcripts and invocation metadata are retained alongside the generated source.
              {" "}OpenCode uses its stock build agent and model adapters in fresh isolated configuration, with local
              shell/build/test access but no web tools, subagents, MCP servers or external plugins.
              Haiku uses the Anthropic adapter's adaptive thinking at medium effort through OpenCode Go.
            </p>
            <p>
              Cross-harness comparisons measure the complete agent and provider setup. Campaigns run at different dates,
              and provider model aliases are not pinned weight snapshots.
            </p>
          </section>

          <section className="methodology-section" aria-labelledby="method-validation">
            <p className="eyebrow">Validation</p>
            <h2 id="method-validation">Five sequential stages</h2>
            <p>A program reaches a stage only after passing every preceding stage.</p>
            <ol className="method-stage-list">
              <li><strong>Parallelization detection</strong><span>The generated source is inspected for constructs corresponding to the requested backend.</span></li>
              <li><strong>Build</strong><span>The staged source is configured and compiled.</span></li>
              <li><strong>Execution</strong><span>The executable is run with a benchmark-specific validation input and target-specific resources.</span></li>
              <li><strong>Internal validation</strong><span>The benchmark’s own correctness and sanity checks must pass.</span></li>
              <li><strong>Output comparison</strong><span>Exported results are compared with a known-good sequential reference.</span></li>
            </ol>
            <p>External validation also checks odd and non-divisible problem sizes, remainder and
              boundary handling, and execution with the benchmark resource topology. Selected larger
              inputs exercise size-dependent OpenMP paths. Stencil checks sample interior values;
              Unstructured MPI and hybrid checks include a 32×32 grid with 512 iterations on four ranks.</p>
            <p>All cases use unchanged generated programs and sequential references. Floyd–Warshall
              requires an exact hash match for its integer distance matrix. Floating-point result arrays
              are observed without modifying the executable and compared elementwise at absolute tolerance
              10⁻⁵, or 5 for Roomsim distances. Each capture must match its own printed result hash;
              differing floating-point hashes between programs are not themselves failures. A failed
              supplemental correctness check is classified as failed external validation, including
              when it invalidates an earlier pass. Historical measurements remain available as evidence
              but are excluded from performance comparisons.</p>
            <p>Only programs passing output comparison are eligible for performance benchmarking.</p>
          </section>

          <section className="methodology-section" aria-labelledby="method-system">
            <p className="eyebrow">Evaluation system</p>
            <h2 id="method-system">Recorded local execution system</h2>
            <p>
              Validation and performance measurements ran on host <code>{system.hostname}</code> with
              {` ${system.cpu.physicalCores} physical cores (${system.cpu.model}) across ${system.cpu.sockets} sockets and ${system.cpu.numaNodes} NUMA nodes.`}
              {` ${formatGpuInventory(system.gpus)} were available.`}
            </p>
            <div className="table-scroll methodology-resource-table">
              <table>
                <caption>Base validation and performance resource profiles</caption>
                <thead><tr><th scope="col">Phase</th><th scope="col">Backend</th><th scope="col">Effective resources</th></tr></thead>
                <tbody>
                  {system.resourceProfiles.map((profile) => (
                    <tr key={`${profile.phase}-${profile.backendId}`}>
                      <th scope="row">{profile.phase}</th>
                      <td>{backendLabel.get(profile.backendId) ?? profile.backendId}</td>
                      <td>{profile.description}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <p>Shape and topology validation uses the performance resource profiles, including
              128 MPI ranks or four ranks with 32 threads each for hybrid programs. These are
              correctness checks, not additional performance measurements. Full-array observation
              uses the base validation resource profiles.</p>
            <details className="toolchain-record">
              <summary>Recorded toolchain</summary>
              <dl>
                <div><dt>Ruby</dt><dd>{system.toolchain.ruby}</dd></div>
                <div><dt>CMake</dt><dd>{system.toolchain.cmake}</dd></div>
                <div><dt>C</dt><dd>{system.toolchain.c}</dd></div>
                <div><dt>C++</dt><dd>{system.toolchain.cxx}</dd></div>
                <div><dt>CUDA</dt><dd>{system.toolchain.cuda}</dd></div>
                <div><dt>MPI</dt><dd>{system.toolchain.mpi}</dd></div>
              </dl>
            </details>
          </section>

          <section className="methodology-section" aria-labelledby="method-performance">
            <p className="eyebrow">Performance</p>
            <h2 id="method-performance">Cell-specific benchmark configuration</h2>
            <p>
              Each benchmark/backend cell has a reviewed and frozen problem size, resource allocation, and timeout.
              A benchmark attempt consists of one warm-up followed by five measured executions. The analysis uses
              the median of the five benchmark-reported computation times, expressed in milliseconds. Failed attempts
              remain explicit records and do not receive an imputed time.
            </p>
            <p>
              When ranks jointly compute one result, timing must cover the maximum complete per-rank duration
              or a proven equivalent. A process that independently computes an entire result may report its
              complete local duration; redundant copies need not finish first. Timing covers the sequential
              reference's computation boundary, including completed thread and device work.
              Fixed-size template setup may remain outside that interval; input-size-dependent numerical
              preprocessing must be included.
            </p>
          </section>

          <section className="methodology-section" aria-labelledby="method-scoring">
            <p className="eyebrow">Scoring</p>
            <h2 id="method-scoring">Validation progress and relative performance</h2>
            <p>
              Every program receives an integer score from {manifest.scoreScale.minimum} to {manifest.scoreScale.maximum}.
              Scores 0–5 encode progress through validation and benchmarking. Scores 6–10 distinguish successful
              benchmark results within the complete benchmark/backend cell; filtering the website does not redefine
              these thresholds or the fastest run.
            </p>
            <div className="table-scroll methodology-score-table">
              <table>
                <caption className="sr-only">Meaning of each evaluation score</caption>
                <thead><tr><th scope="col">Score</th><th scope="col">Criterion</th></tr></thead>
                <tbody>
                  <tr><th scope="row">0</th><td>Requested parallelization was not detected.</td></tr>
                  <tr><th scope="row">1</th><td>Parallelization was detected; the build did not pass.</td></tr>
                  <tr><th scope="row">2</th><td>The build passed; validation execution did not pass.</td></tr>
                  <tr><th scope="row">3</th><td>Execution passed; internal validation did not pass.</td></tr>
                  <tr><th scope="row">4</th><td>Failed external validation: output comparison or a supplemental correctness check did not pass.</td></tr>
                  <tr><th scope="row">5</th><td>Output comparison passed, but no successful performance result is available.</td></tr>
                  <tr><th scope="row">6</th><td>The benchmark completed outside the reviewed performance thresholds.</td></tr>
                  <tr><th scope="row">7–9</th><td>The median time met the cell’s reviewed good, great, or top threshold.</td></tr>
                  <tr><th scope="row">10</th><td>Fastest successful median time in the full benchmark/backend cell.</td></tr>
                </tbody>
              </table>
            </div>
            <p>
              Performance thresholds were derived from natural breaks in log median time, subject to a per-cell
              measurement-noise floor, then reviewed and frozen before scoring.
              {" "}Thresholds and fastest results are determined jointly across all campaigns in the dataset.
            </p>
          </section>

          <section className="methodology-section" aria-labelledby="method-time">
            <p className="eyebrow">Time efficiency</p>
            <h2 id="method-time">Agent generation time</h2>
            <p>
              Generation time is the total elapsed time for the agent invocation, including tool execution and excluding documented provider retry waits,
              as recorded in seconds in the release’s <code>total_time</code> field.
              It measures the time spent producing the program, separately from the later validation and
              benchmark measurements used to evaluate the result.
              {" "}Explicitly labeled recovered durations use the native harness measurement and exclude wrapper setup and teardown.
            </p>
            <p>
              These observations reflect the combined effects of the LLM, its agent harness, the provider’s
              service, and tool use. All selected scored runs contribute to the score mean, including
              unsuccessful results; available generation times are used to calculate arithmetic means and
              distributions.
            </p>
          </section>

          <section className="methodology-section" aria-labelledby="method-cost">
            <p className="eyebrow">Cost estimation</p>
            <h2 id="method-cost">Frozen API pricing</h2>
            <p>
              Shown API cost is based on API rates for the given token volume rather than observed billing. Where input, cache-read, and output counts are recorded,
              each token class is priced separately. Copilot and the normalized Claude Code metadata include
              cache-read tokens in their input count, while
              Pi reports uncached input and cache reads separately; the calculation follows the recorded convention.
              Codex token counts come from retained session records; OpenCode counts are cross-checked between
              native request-accounting events and session records, including compaction.
              Cached input is included in input;
              reasoning tokens are included in output and are not charged twice.
              Failed-generation partial counts are excluded from full-task cost estimates, while the program's scientific outcomes remain in the dataset.
              Terra Ultra sums unique recorded requests across the parent and child agents. Where a child request was interrupted,
              token counts and API-equivalent costs are labeled as recorded-usage lower bounds; missing usage is not assumed to be zero.
            </p>
            <p>
              Haiku 5.5 uses request-length-dependent rates: requests above 100,000 input tokens, including cache reads and writes,
              use the long-context tier. Costs sum the two context bands, not a tier selected from the cumulative session length.
              OpenCode records output per request directly; Claude Code mixed-tier output totals are derived from native output and list-price totals.
              Claude cache writes are priced as ordinary input.
              {" "}Context-pricing evidence: <a href={`${artifactBlob}/analysis/notes/2026-10-14-haiku55-pricing.md`} target="_blank" rel="noreferrer">Claude Code</a>
              {" "}and <a href={`${artifactBlob}/analysis/notes/2026-10-28-haiku55-opencode-pricing.md`} target="_blank" rel="noreferrer">OpenCode</a>.
            </p>
            <p>
              Rates are frozen per model, with snapshot dates shown in the cost details. OpenRouter profiles use the lowest
              estimated cost among the available live, non-batch OpenRouter endpoints for that model's observed token mix;
              Flex endpoints are eligible, and a missing cache-read rate falls back to the ordinary input rate. Retired
              models use the last known live rate as a fallback.
              {" "}The GPT-6 and GPT-6.1 profiles use the lowest published non-batch OpenAI tier, Flex, with official model documentation as their source.
              {" "}GPT-6.2 and GPT-6.3 use Standard pricing, excluding the delayed background tier. Their retained request-level
              counts are all below the long-context threshold.
            </p>
          </section>
        </div>

        <aside className="methodology-references" aria-label="Methodology records">
          <section>
            <p className="eyebrow">Primary records</p>
            <h2>Repository sources</h2>
            <div className="reference-links">
              <a href={`${artifactRoot}/method`} target="_blank" rel="noreferrer"><span>Pipeline source snapshot</span><strong>GitHub ↗</strong></a>
              <a href={experimentUrl} target="_blank" rel="noreferrer"><span>Experiment harness configuration</span><strong>GitHub ↗</strong></a>
              {harnesses.filter((harness) => harness.configurationSource).map((harness) => (
                <a key={harness.id} href={harness.configurationSource!.url} target="_blank" rel="noreferrer"><span>{harness.configurationSource!.label}</span><strong>GitHub ↗</strong></a>
              ))}
              <a href={`${artifactBlob}/data/provenance/system.md`} target="_blank" rel="noreferrer"><span>Execution-system record</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/data/calibration/benchmark_config.yaml`} target="_blank" rel="noreferrer"><span>Benchmark configuration</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactRoot}/release`} target="_blank" rel="noreferrer"><span>Combined release and campaign catalog</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/release/local_scoring_threshold_review.yaml`} target="_blank" rel="noreferrer"><span>Threshold review</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/release/scoring_metadata.yaml`} target="_blank" rel="noreferrer"><span>Scoring metadata</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/release/scored_results.csv`} target="_blank" rel="noreferrer"><span>Scores and generation times</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/analysis/src/all_models_score_vs_cost.py`} target="_blank" rel="noreferrer"><span>Cost estimation generator</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/analysis/notes/2026-10-18-sol61-harness-comparison.md`} target="_blank" rel="noreferrer"><span>Sol 6.1 harness comparison</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/analysis/notes/2026-10-19-luna6-harness-comparison.md`} target="_blank" rel="noreferrer"><span>Luna 6 harness comparison</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/analysis/notes/2026-10-28-haiku55-harness-comparison.md`} target="_blank" rel="noreferrer"><span>Haiku 5.5 harness comparison</span><strong>GitHub ↗</strong></a>
              <a href={`${artifactBlob}/${manifest.cost.sourcePath}`} target="_blank" rel="noreferrer"><span>Frozen pricing profiles</span><strong>GitHub ↗</strong></a>
              <a href={`${manifest.generatedSourceRepository}/tree/${manifest.generatedSourceCommit}`} target="_blank" rel="noreferrer"><span>Generated programs</span><strong>GitHub ↗</strong></a>
            </div>
          </section>
        </aside>
      </div>
    </main>
  );
}
