import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { describe, expect, it, vi } from "vitest";

import { App } from "./App";
import { DatasetProvider } from "./data/context";
import { manifestFixture } from "./test/fixtures";

const fixtures = vi.hoisted(() => ({
  dataset: null as null | { manifest: unknown; scoreCube: unknown },
  runs: null as null | unknown[],
  costDataset: null as null | unknown,
  timeDataset: null as null | unknown,
  runError: null as Error | null,
  costError: null as Error | null,
  timeError: null as Error | null,
}));

vi.mock("./data/client", async () => {
  const actual = await vi.importActual<typeof import("./data/client")>("./data/client");
  return {
    ...actual,
    loadDataset: vi.fn(async () => fixtures.dataset),
    loadRuns: vi.fn(async () => {
      if (fixtures.runError) throw fixtures.runError;
      return fixtures.runs;
    }),
    loadCellRuns: vi.fn(async () => {
      if (fixtures.runError) throw fixtures.runError;
      return fixtures.runs;
    }),
    loadCostDataset: vi.fn(async () => {
      if (fixtures.costError) throw fixtures.costError;
      return fixtures.costDataset;
    }),
    loadTimeDataset: vi.fn(async () => {
      if (fixtures.timeError) throw fixtures.timeError;
      return fixtures.timeDataset;
    }),
    loadRunById: vi.fn(async (_manifest, id: string) => fixtures.runs?.find((run: any) => run.id === id) ?? null),
  };
});

vi.mock("./components/VegaChart", () => ({
  VegaChart: ({ ariaLabel, onDatumClick }: { ariaLabel: string; onDatumClick?: (datum: Record<string, unknown>) => void }) => {
    const scores = ariaLabel.startsWith("Score distribution chart");
    const benchmarkComplexity = ariaLabel.startsWith("Benchmark complexity violin chart");
    const targetComplexity = ariaLabel.startsWith("Target complexity violin chart");
    const performance = ariaLabel.startsWith("Performance chart");
    const cost = ariaLabel.startsWith("Cost efficiency chart");
    const time = ariaLabel.startsWith("Time efficiency chart");
    const timeDistribution = ariaLabel.startsWith("Time distribution chart");
    const label = time ? "Synthetic time point" : timeDistribution ? "Synthetic time outlier" : scores
      ? "Synthetic score point"
      : benchmarkComplexity
        ? "Synthetic benchmark violin"
        : targetComplexity
          ? "Synthetic target violin"
          : performance
            ? "Synthetic performance point"
          : cost
            ? "Synthetic cost point"
          : "Synthetic chart segment";
    return (
      <button
        type="button"
        onClick={() => onDatumClick?.(
          time ? { modelId: "model/a?x" } : timeDistribution ? { runId: "bench&one_model/a?x_gpu+x_r1" } : scores
            ? { runId: "bench&one_model/a?x_gpu+x_r1" }
            : benchmarkComplexity
              ? { categoryType: "benchmark", categoryId: "bench&one" }
            : targetComplexity
              ? { categoryType: "backend", categoryId: "gpu+x" }
              : performance
                ? { runId: "bench&one_model/a?x_gpu+x_r2" }
                : cost
                  ? { modelId: "model/a?x" }
                : { modelId: "model/a?x", bandId: "invalid" },
        )}
      >
        {label}
      </button>
    );
  },
}));

async function renderApp(initial = "/tiers", options: { runs?: unknown[]; runError?: Error; costError?: Error; timeError?: Error; costDataset?: unknown; timeDataset?: unknown } = {}) {
  const { costDatasetFixture, timeDatasetFixture, manifestFixture, scoreCubeFixture, runsFixture } = await import("./test/fixtures");
  fixtures.dataset = { manifest: manifestFixture, scoreCube: scoreCubeFixture };
  fixtures.runs = options.runs ?? runsFixture;
  fixtures.costDataset = options.costDataset ?? costDatasetFixture;
  fixtures.timeDataset = options.timeDataset ?? timeDatasetFixture;
  fixtures.runError = options.runError ?? null;
  fixtures.costError = options.costError ?? null;
  fixtures.timeError = options.timeError ?? null;
  const rendered = render(<MemoryRouter initialEntries={[initial]}><DatasetProvider><App /></DatasetProvider></MemoryRouter>);
  await screen.findByRole("link", { name: "LLM Autoparallelization Benchmark home" });
  return rendered;
}

describe("explorer routing", () => {
  it("labels model-caused termination independently of scientific validation", async () => {
    const { runsFixture, costDatasetFixture } = await import("./test/fixtures");
    const runs = structuredClone(runsFixture);
    const costDataset = structuredClone(costDatasetFixture);
    const costRun = costDataset.runs.find((run) => run.id === runs[0]!.id)!;
    Object.assign(costRun, { inputTokens: null, cachedInputTokens: null, outputTokens: null, totalTokens: null, estimatedCostUsd: null });
    runs[0]!.generationTermination = { outcome: "generation_model_terminated", reason: "model_caused_termination", usageComplete: false,
      partialTotalTokens: 2330386, evidenceSha256: "b".repeat(64), evidenceUrl: "https://example.test/termination.json" };
    await renderApp(`/run/${encodeURIComponent(runs[0]!.id)}`, { runs, costDataset });
    expect(await screen.findByText("Model-caused termination.")).toBeInTheDocument();
    expect(await screen.findByRole("heading", { name: "Estimated API cost unavailable" })).toBeInTheDocument();
    expect(screen.getByText(/Usage is incomplete/)).toHaveTextContent("lower bound is not used as a full-task cost estimate");
    expect(screen.getByRole("link", { name: /Termination evidence/ })).toHaveAttribute("href", "https://example.test/termination.json");
  });
  it("distinguishes a protocol failure from a command terminating the process", async () => {
    const { runsFixture, costDatasetFixture } = await import("./test/fixtures");
    const runs = structuredClone(runsFixture);
    const costDataset = structuredClone(costDatasetFixture);
    const costRun = costDataset.runs.find((run) => run.id === runs[0]!.id)!;
    Object.assign(costRun, { inputTokens: null, cachedInputTokens: null, outputTokens: null, totalTokens: null, estimatedCostUsd: null });
    runs[0]!.generationTermination = { outcome: "generation_model_terminated", reason: "model_protocol_failure", usageComplete: false,
      partialTotalTokens: 72920, evidenceSha256: "b".repeat(64), evidenceUrl: "https://example.test/protocol.json" };
    await renderApp(`/run/${encodeURIComponent(runs[0]!.id)}`, { runs, costDataset });
    expect(await screen.findByText("Model-caused protocol failure.")).toBeInTheDocument();
    expect(screen.getByText(/provider prompt-rendering error/)).toHaveTextContent("malformed model-generated tool arguments");
    expect(screen.queryByText(/A generated shell command terminated/)).not.toBeInTheDocument();
    expect(await screen.findByRole("heading", { name: "Estimated API cost unavailable" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /Termination evidence/ })).toHaveAttribute("href", "https://example.test/protocol.json");
  });
  it("labels an exhausted generation budget without calling it a model-caused process termination", async () => {
    const { runsFixture, costDatasetFixture } = await import("./test/fixtures");
    const runs = structuredClone(runsFixture);
    const costDataset = structuredClone(costDatasetFixture);
    const costRun = costDataset.runs.find((run) => run.id === runs[0]!.id)!;
    Object.assign(costRun, { inputTokens: null, cachedInputTokens: null, outputTokens: null, totalTokens: null, estimatedCostUsd: null });
    runs[0]!.generationTermination = { outcome: "generation_timeout", reason: "budget_timeout", usageComplete: false,
      partialTotalTokens: 479884, evidenceSha256: "b".repeat(64), evidenceUrl: "https://example.test/observations.jsonl" };
    await renderApp(`/run/${encodeURIComponent(runs[0]!.id)}`, { runs, costDataset });
    expect(await screen.findByText("Generation time limit reached.")).toBeInTheDocument();
    expect(screen.getByText(/four-hour task budget/)).toHaveTextContent("original output was retained without restarting");
    expect(screen.queryByText(/Model-caused termination/)).not.toBeInTheDocument();
    expect(await screen.findByRole("heading", { name: "Estimated API cost unavailable" })).toBeInTheDocument();
    expect(screen.getByText(/Usage is incomplete/)).toHaveTextContent("479,884");
  });
  it("labels a recovered generation duration separately from benchmark timing", async () => {
    const { runsFixture } = await import("./test/fixtures");
    const runs = structuredClone(runsFixture);
    runs[0]!.generationTimeRecovery = {
      source: "claude_result_duration_ms", wrapperExitStatusAvailable: false,
      evidenceSha256: "a".repeat(64), evidenceUrl: "https://example.test/recovery.json",
    };
    await renderApp(`/run/${encodeURIComponent(runs[0]!.id)}`, { runs });
    expect(await screen.findByText("Recovered generation duration.")).toBeInTheDocument();
    expect(screen.getByText(/wrapper exit status is unknown/)).toHaveTextContent("excludes wrapper setup and teardown");
    expect(screen.getByRole("link", { name: /Recovery evidence/ })).toHaveAttribute("href", "https://example.test/recovery.json");
  });
  it("carries model highlights across views and preserves them on filter reset", async () => {
    await renderApp("/tiers?model-set=all&highlight-model=model%2Fa%3Fx&highlight-model=missing&highlight-run=stored-run&highlight-benchmark=bench%26one");
    expect(screen.getByRole("status")).toHaveTextContent("2 highlighted · 1 not shown");
    for (const [view, table] of [["Tiered Success", "Accessible data table"], ["Model Scores", "Accessible statistics table"], ["Cost Efficiency", "Accessible cost efficiency table"], ["Time Efficiency", "Accessible time efficiency table"]] as const) {
      await userEvent.click(screen.getByRole("link", { name: view }));
      await userEvent.click(await screen.findByText(table));
      expect(await screen.findByRole("checkbox", { name: "Highlight Model A" })).toBeChecked();
      expect(screen.getByRole("button", { name: "Highlight mode" })).toHaveAttribute("aria-pressed", "false");
    }
    await userEvent.click(screen.getByRole("button", { name: /Reset/ }));
    expect(screen.getByRole("status")).toHaveTextContent("2 highlighted · 2 not shown");
    expect(screen.getByRole("link", { name: "Cost Efficiency" }).getAttribute("href")).toContain("highlight-model=model%2Fa%3Fx");
    await userEvent.click(screen.getByRole("button", { name: "Clear highlights" }));
    const link = screen.getByRole("link", { name: "Performance" }).getAttribute("href")!;
    expect(link).not.toContain("highlight-model");
    expect(link).toContain("highlight-run=stored-run");
    expect(link).toContain("highlight-benchmark=bench%26one");
  });

  it("keeps highlight controls beside Export and uses Escape to leave selection mode", async () => {
    const { container } = await renderApp("/tiers?model-set=all");
    const actions = within(container.querySelector(".panel-heading .chart-actions")!);
    expect(actions.getByRole("button", { name: "Export" })).toHaveAttribute("title", expect.stringContaining("CSV"));
    await userEvent.click(actions.getByRole("button", { name: "Highlight mode" }));
    expect(actions.getByRole("button", { name: "Highlight mode" })).toHaveAttribute("aria-pressed", "true");
    await userEvent.keyboard("{Escape}");
    expect(actions.getByRole("button", { name: "Highlight mode" })).toHaveAttribute("aria-pressed", "false");
    await userEvent.click(screen.getByText("Accessible data table"));
    await userEvent.click(screen.getByRole("checkbox", { name: "Highlight Model A" }));
    expect(screen.getByRole("status")).toHaveTextContent("1 highlighted");
  });

  it("limits Complexity highlight controls to benchmark rows", async () => {
    await renderApp("/complexity?model-set=all&highlight-benchmark=bench%26one&highlight-model=unknown-model");
    await userEvent.click(screen.getByText("Accessible complexity statistics"));
    expect(screen.getByRole("checkbox", { name: "Highlight Bench & One" })).toBeChecked();
    expect(screen.queryByRole("checkbox", { name: "Highlight GPU + X" })).not.toBeInTheDocument();
    expect(screen.getByRole("status")).toHaveTextContent("1 highlighted");
  });

  it.each(["cost", "time"] as const)("retains unavailable %s highlights without creating plotted observations", async (kind) => {
    const { costDatasetFixture, timeDatasetFixture } = await import("./test/fixtures");
    await renderApp(`/${kind}?model-set=all&highlight-model=model%2Fa%3Fx`, {
      costDataset: { ...costDatasetFixture, runs: costDatasetFixture.runs.map((run) => ({ ...run, estimatedCostUsd: null })) },
      timeDataset: { ...timeDatasetFixture, runs: timeDatasetFixture.runs.map((run) => ({ ...run, generationTimeSeconds: null })) },
    });
    await userEvent.click(await screen.findByText(`Accessible ${kind} efficiency table`));
    expect(screen.getByRole("status")).toHaveTextContent("1 highlighted · 1 not shown");
    const checkbox = screen.getByRole("checkbox", { name: "Highlight Model A" });
    expect(checkbox).toBeChecked();
    expect(screen.queryByText(`Synthetic ${kind} point`)).not.toBeInTheDocument();
    await userEvent.click(checkbox);
    expect(checkbox).not.toBeChecked();
  });

  it("preserves run highlights and legacy focus through result navigation", async () => {
    const id = "bench&one_model/a?x_gpu+x_r2";
    await renderApp(`/performance?model-set=all&focus=model%2Fa%3Fx&highlight-run=${encodeURIComponent(id)}`);
    await userEvent.click(await screen.findByText("Accessible performance statistics"));
    expect(screen.getByRole("checkbox", { name: `Highlight run ${id}` })).toBeChecked();
    await userEvent.click(screen.getByRole("button", { name: "Synthetic performance point" }));
    const back = await screen.findByRole("link", { name: /Back to performance/ });
    expect(back).toHaveAttribute("href", expect.stringContaining(`highlight-run=${encodeURIComponent(id)}`));
    expect(back).toHaveAttribute("href", expect.stringContaining("focus=model%2Fa%3Fx"));
    expect(screen.getByRole("link", { name: /Performance in this benchmark cell/ })).toHaveAttribute("href", expect.stringContaining("highlight-run="));
  });

  it.each(["cost", "time"] as const)("reports %s Pareto membership in the accessible table", async (kind) => {
    const { costDatasetFixture, timeDatasetFixture } = await import("./test/fixtures");
    const { container } = await renderApp(`/${kind}?model-set=all`, {
      costDataset: { ...costDatasetFixture, runs: costDatasetFixture.runs.map((run) => ({ ...run, estimatedCostUsd: run.modelId === "unknown-model" ? 30 : 60 })) },
      timeDataset: { ...timeDatasetFixture, runs: timeDatasetFixture.runs.map((run) => ({ ...run, generationTimeSeconds: run.modelId === "unknown-model" ? 30 : 60 })) },
    });
    expect(await screen.findByText("Pareto front", { selector: ".pareto-legend-label" })).toBeInTheDocument();
    await userEvent.click(screen.getByText(`Accessible ${kind} efficiency table`));
    const table = within(container.querySelector(`.${kind}-data table`)!);
    const column = table.getAllByRole("columnheader").findIndex((header) => header.textContent === "Pareto front");
    expect(within(table.getByRole("row", { name: /^Model A / })).getAllByRole("cell")[column - 1]).toHaveTextContent(/^No$/);
    expect(within(table.getByRole("row", { name: /^unknown-model / })).getAllByRole("cell")[column - 1]).toHaveTextContent(/^Yes$/);
  });

  it.each(["cost", "time"] as const)("does not classify unavailable %s models as dominated", async (kind) => {
    const { costDatasetFixture, timeDatasetFixture } = await import("./test/fixtures");
    await renderApp(`/${kind}?model-set=all`, {
      costDataset: { ...costDatasetFixture, runs: costDatasetFixture.runs.map((run) => ({ ...run, estimatedCostUsd: null })) },
      timeDataset: { ...timeDatasetFixture, runs: timeDatasetFixture.runs.map((run) => ({ ...run, generationTimeSeconds: null })) },
    });
    await userEvent.click(await screen.findByText(`Accessible ${kind} efficiency table`));
    expect(screen.getAllByRole("cell", { name: "Not evaluated" })).toHaveLength(2);
    expect(screen.queryByText("Pareto front", { selector: ".pareto-legend-label" })).not.toBeInTheDocument();
  });

  it("shares filters with Time Efficiency and keeps scale defaults scoped to each page", async () => {
    await renderApp("/cost?model=model%2Fa%3Fx&benchmark=bench%26one&backend=gpu%2Bx&scale=linear");
    await userEvent.click(screen.getByRole("link", { name: "Time Efficiency" }));
    expect(await screen.findByRole("heading", { name: "Time Efficiency" })).toBeInTheDocument();
    await waitFor(() => expect(screen.getByLabelText("Current time efficiency selection summary")).toHaveTextContent(/1 model\s*2 scores\s*2 times/));
    expect(screen.getByRole("combobox", { name: "Time scale" })).toHaveValue("linear");
    await userEvent.selectOptions(screen.getByRole("combobox", { name: "Time scale" }), "log");
    await userEvent.click(screen.getByRole("button", { name: "Synthetic time outlier" }));
    expect(await screen.findByRole("heading", { name: "1 min generation time" })).toBeInTheDocument();
    const back = screen.getByRole("link", { name: /Back to Time Efficiency/ });
    expect(back).toHaveAttribute("href", "/time?model=model%2Fa%3Fx&benchmark=bench%26one&backend=gpu%2Bx&scale=log");
    await userEvent.click(back);
    expect(await screen.findByRole("combobox", { name: "Time scale" })).toHaveValue("log");
    await userEvent.click(await screen.findByRole("button", { name: "Synthetic time point" }));
    expect(await screen.findByRole("heading", { name: "Runs" })).toBeInTheDocument();
    await userEvent.click(screen.getByRole("link", { name: "Time Efficiency" }));
    await userEvent.selectOptions(screen.getByRole("combobox", { name: "Time scale" }), "log");
    await userEvent.click(screen.getByRole("button", { name: /Reset/ }));
    expect(screen.getByRole("combobox", { name: "Time scale" })).toHaveValue("linear");
    await userEvent.click(screen.getByRole("link", { name: "Cost Efficiency" }));
    expect(screen.getByRole("combobox", { name: "Cost scale" })).toHaveValue("log");
  });

  it("distinguishes empty selections from unavailable timings and recovers after a load failure", async () => {
    const failed = await renderApp("/time", { timeError: new Error("Temporary failure") });
    expect(await screen.findByText("The time observations could not be loaded.")).toBeInTheDocument();
    fixtures.timeError = null;
    await userEvent.click(screen.getByRole("button", { name: "Try again" }));
    expect(await screen.findByRole("button", { name: "Synthetic time point" })).toBeInTheDocument();
    failed.unmount();
    const empty = await renderApp("/time?benchmark=missing-cell");
    expect(await screen.findByText("This filter combination has no scored runs.")).toBeInTheDocument();
    empty.unmount();
    const { timeDatasetFixture } = await import("./test/fixtures");
    await renderApp("/time", { timeDataset: { ...timeDatasetFixture, runs: timeDatasetFixture.runs.map((run) => ({ ...run, generationTimeSeconds: null })) } });
    expect(await screen.findByText("Generation times are unavailable for this selection.")).toBeInTheDocument();
    expect(screen.getByText(/scored runs have no generation time/)).toBeInTheDocument();
    expect(screen.getByText("Accessible time efficiency table")).toBeInTheDocument();
  });

  it("announces loading while time data is pending", async () => {
    await renderApp("/time", { timeDataset: new Promise(() => {}) });
    expect(screen.getByText("Loading time records…")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Export" })).toBeDisabled();
  });

  it("drills from a tier segment to filtered runs and preserves context in detail", async () => {
    await renderApp("/tiers?benchmark=bench%26one&backend=gpu%2Bx");
    await userEvent.click(screen.getByRole("button", { name: "Synthetic chart segment" }));
    expect(await screen.findByRole("heading", { name: "Runs" })).toBeInTheDocument();
    await waitFor(() => expect(screen.getByText("1 matching runs")).toBeInTheDocument());
    await userEvent.click(screen.getByRole("link", { name: "bench&one_model/a?x_gpu+x_r1" }));
    expect(await screen.findByRole("heading", { name: "bench&one_model/a?x_gpu+x_r1" })).toBeInTheDocument();
    expect(screen.queryByRole("heading", { name: "Winning implementation analysis" })).not.toBeInTheDocument();
    expect(screen.getByRole("link", { name: /Generated source directory/ })).toHaveAttribute("target", "_blank");
    expect(screen.getByRole("link", { name: /Back to matching runs/ })).toHaveAttribute("href", expect.stringContaining("benchmark=bench%26one"));
    const performanceLink = screen.getByRole("link", { name: /Performance in this benchmark cell/ });
    expect(performanceLink).toHaveAttribute("href", expect.stringContaining("model=model%2Fa%3Fx"));
    expect(performanceLink).toHaveAttribute("href", expect.stringContaining("focus=model%2Fa%3Fx"));
  });

  it("restores repeated special-character filters from the URL and can reset them", async () => {
    const { container } = await renderApp("/tiers?model=model%2Fa%3Fx&benchmark=bench%26one&backend=gpu%2Bx&sort=strongest");
    const summaries = container.querySelectorAll(".filter-menu > summary > strong");
    expect(summaries[0]).toHaveTextContent("Model A");
    expect(summaries[1]).toHaveTextContent("Bench & One");
    expect(summaries[2]).toHaveTextContent("GPU + X");
    expect(screen.getByRole("combobox", { name: "Order" })).toHaveValue("strongest");
    fireEvent.click(screen.getByRole("button", { name: /Reset/ }));
    expect(container.querySelector(".filter-menu > summary > strong")).toHaveTextContent("Default");
  });

  it("starts with the named default model set and keeps all-selection modes distinct", async () => {
    const { container } = await renderApp();
    const modelMenu = container.querySelector<HTMLDetailsElement>(".filter-menu")!;
    const modelSummary = within(modelMenu).getByText("Default", { selector: "summary strong" });
    expect(screen.getByLabelText("Current selection summary")).toHaveTextContent(/1 model\s*1 run/);

    await userEvent.click(modelMenu.querySelector("summary")!);
    expect(within(modelMenu).getByRole("checkbox", { name: "Model A" })).not.toBeChecked();
    expect(within(modelMenu).getByRole("checkbox", { name: "unknown-model" })).toBeChecked();
    expect(within(modelMenu).getByRole("button", { name: "Default", pressed: true })).toBeInTheDocument();

    await userEvent.click(within(modelMenu).getByRole("button", { name: /^All$/ }));
    expect(modelSummary).toHaveTextContent("All models");
    expect(screen.getByRole("link", { name: "Model Scores" })).toHaveAttribute("href", "/scores?model-set=all");

    await userEvent.click(within(modelMenu).getByRole("button", { name: "Select all" }));
    expect(modelSummary).toHaveTextContent("2 models");
    const explicitSelection = new URL(screen.getByRole("link", { name: "Model Scores" }).getAttribute("href")!, "https://example.test");
    expect(explicitSelection.searchParams.getAll("model")).toEqual(["model/a?x", "unknown-model"]);
    expect(explicitSelection.searchParams.has("model-set")).toBe(false);

    await userEvent.click(within(modelMenu).getByRole("button", { name: "Default" }));
    expect(modelSummary).toHaveTextContent("Default");
    expect(screen.getByRole("link", { name: "Model Scores" })).toHaveAttribute("href", "/scores");
  });

  it("loads filtered model-score distributions and returns from a selected run with context", async () => {
    await renderApp("/scores?model=model%2Fa%3Fx&benchmark=bench%26one&backend=gpu%2Bx&sort=strongest");
    expect(await screen.findByRole("heading", { name: "Model Scores" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Model Scores" })).toHaveClass("active");
    expect(screen.getByRole("combobox", { name: "Order" })).toHaveValue("strongest");
    await waitFor(() => expect(screen.getByLabelText("Current score selection summary")).toHaveTextContent(/1 model\s*2 runs\s*6\.00 mean score/));
    expect(screen.getByText("Synthetic score point")).toBeInTheDocument();

    await userEvent.click(screen.getByRole("button", { name: "Synthetic score point" }));
    expect(await screen.findByRole("heading", { name: "bench&one_model/a?x_gpu+x_r1" })).toBeInTheDocument();
    const back = screen.getByRole("link", { name: /Back to Model Scores/ });
    expect(back).toHaveAttribute("href", expect.stringContaining("/scores?model=model%2Fa%3Fx"));
    expect(back).toHaveAttribute("href", expect.stringContaining("benchmark=bench%26one"));
    expect(back).toHaveAttribute("href", expect.stringContaining("backend=gpu%2Bx"));
    expect(back).toHaveAttribute("href", expect.stringContaining("sort=strongest"));
  });

  it("preserves wildcard model selection through score details and complexity drill-down", async () => {
    const scoreView = await renderApp("/scores?model-set=all");
    await userEvent.click(await screen.findByRole("button", { name: "Synthetic score point" }));
    expect(await screen.findByRole("link", { name: /Back to Model Scores/ })).toHaveAttribute(
      "href", expect.stringContaining("model-set=all"),
    );
    const performanceLink = screen.getByRole("link", { name: /Performance in this benchmark cell/ });
    expect(performanceLink).toHaveAttribute("href", expect.stringContaining("model-set=all"));
    expect(performanceLink).toHaveAttribute("href", expect.stringContaining("focus=model%2Fa%3Fx"));
    scoreView.unmount();

    await renderApp("/complexity?model-set=all");
    await userEvent.click(screen.getByRole("button", { name: "Synthetic benchmark violin" }));
    expect(await screen.findByRole("heading", { name: "Runs" })).toBeInTheDocument();
    await waitFor(() => expect(screen.getByText("3 matching runs")).toBeInTheDocument());
    expect(screen.getByRole("link", { name: "Model Scores" })).toHaveAttribute("href", expect.stringContaining("model-set=all"));
  });

  it("adds a directly opened result model to the focused performance comparison", async () => {
    await renderApp("/run/bench%26one_model%2Fa%3Fx_gpu%2Bx_r1");
    const performanceLink = await screen.findByRole("link", { name: /Performance in this benchmark cell/ });
    expect(performanceLink).toHaveAttribute("href", expect.stringContaining("focus=model%2Fa%3Fx"));
    expect(await screen.findByRole("heading", { name: /estimated API cost$/ })).toBeInTheDocument();
    const tokenUsage = screen.getByLabelText("Token consumption");
    expect(tokenUsage).toHaveTextContent(/Priced token volume\s*120/);
    expect(tokenUsage).toHaveTextContent(/Input tokens \(cache included\)\s*100/);
    expect(tokenUsage).toHaveTextContent(/Cached input tokens\s*80/);
    expect(tokenUsage).toHaveTextContent(/Output tokens\s*20/);
    expect(screen.getByRole("link", { name: /This model in Cost Efficiency/ })).toHaveAttribute(
      "href", expect.stringContaining("/cost?benchmark=bench%26one&backend=gpu%2Bx&model=model%2Fa%3Fx"),
    );

    await userEvent.click(performanceLink);
    expect(await screen.findByRole("heading", { name: "Performance" })).toBeInTheDocument();
    await waitFor(() => expect(screen.getByLabelText("Current performance selection summary")).toHaveTextContent(/2 models/));
  });

  it("renders an analyzed run as a final Markdown card without repeating the run title", async () => {
    const runId = "bench&one_model/a?x_gpu+x_r2";
    const { container } = await renderApp(`/run/${encodeURIComponent(runId)}`);

    expect(await screen.findByRole("heading", { name: runId, level: 1 })).toBeInTheDocument();
    expect(screen.getAllByRole("heading", { name: runId })).toHaveLength(1);
    const analysisCard = screen.getByRole("region", { name: "Winning implementation analysis" });
    expect(within(analysisCard).getByRole("heading", { name: "Scope", level: 3 })).toBeInTheDocument();
    expect(within(analysisCard).getByText("winning implementation")).toHaveProperty("tagName", "STRONG");
    expect(within(analysisCard).getByRole("table")).toBeInTheDocument();
    expect(within(analysisCard).getByRole("link", { name: "Retained evidence" })).toHaveAttribute(
      "href", `${manifestFixture.artifactRepository}/blob/${manifestFixture.artifactCommit}/analysis/notes/probe.json`,
    );
    expect(within(analysisCard).getByRole("list")).toHaveTextContent("No benchmark measurements changed.");
    expect(analysisCard.previousElementSibling).toHaveClass("detail-grid");
  });

  it("shows explicit empty and error states for model-score observations", async () => {
    const empty = await renderApp("/scores?benchmark=missing-cell");
    expect(await screen.findByRole("heading", { name: "This filter combination has no scored runs." })).toBeInTheDocument();
    empty.unmount();

    await renderApp("/scores", { runError: new Error("synthetic shard failure") });
    expect(await screen.findByRole("heading", { name: "The score observations could not be loaded." })).toBeInTheDocument();
    expect(screen.getByText("synthetic shard failure")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Try again" })).toBeInTheDocument();
  });

  it("loads a performance cell, restores its controls, and returns from a selected run", async () => {
    await renderApp("/performance?model=model%2Fa%3Fx&mode=relative&scale=linear&ranges=shown&order=slowest");
    expect(await screen.findByRole("heading", { name: "Performance" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Performance" })).toHaveClass("active");
    expect(screen.getByRole("combobox", { name: "Benchmark" })).toHaveValue("bench&one");
    expect(screen.getByRole("combobox", { name: "Target" })).toHaveValue("gpu+x");
    expect(screen.getByRole("combobox", { name: "Values" })).toHaveValue("relative");
    expect(screen.getByRole("combobox", { name: "Scale" })).toHaveValue("linear");
    expect(screen.getByRole("combobox", { name: "Order" })).toHaveValue("slowest");
    expect(screen.getByRole("checkbox", { name: "Show measurement ranges" })).toBeChecked();
    await waitFor(() => expect(screen.getByLabelText("Current performance selection summary")).toHaveTextContent(/1 model\s*1 timed\s*1 omitted/));
    expect(screen.getByText("Synthetic performance point")).toBeInTheDocument();

    await userEvent.click(screen.getByRole("button", { name: "Synthetic performance point" }));
    expect(await screen.findByRole("heading", { name: "bench&one_model/a?x_gpu+x_r2" })).toBeInTheDocument();
    const back = screen.getByRole("link", { name: /Back to performance/ });
    expect(back).toHaveAttribute("href", expect.stringContaining("/performance?model=model%2Fa%3Fx"));
    expect(back).toHaveAttribute("href", expect.stringContaining("mode=relative"));
    expect(back).toHaveAttribute("href", expect.stringContaining("ranges=shown"));
  });

  it("loads filtered score and cost aggregates, restores scale, and drills into runs", async () => {
    await renderApp("/cost?model=model%2Fa%3Fx&benchmark=bench%26one&backend=gpu%2Bx&scale=linear");
    expect(await screen.findByRole("heading", { name: "Cost Efficiency" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Cost Efficiency" })).toHaveClass("active");
    expect(screen.getByRole("combobox", { name: "Cost scale" })).toHaveValue("linear");
    await waitFor(() => expect(screen.getByLabelText("Current cost efficiency selection summary")).toHaveTextContent(/1 model\s*2 scores\s*2 costs/));
    expect(screen.getByText("Synthetic cost point")).toBeInTheDocument();

    await userEvent.click(screen.getByRole("button", { name: "Synthetic cost point" }));
    expect(await screen.findByRole("heading", { name: "Runs" })).toBeInTheDocument();
    expect(screen.getByText("Model A", { selector: ".filter-menu summary strong" })).toBeInTheDocument();
    expect(screen.getByText("Bench & One", { selector: ".filter-menu summary strong" })).toBeInTheDocument();
    expect(screen.getByText("GPU + X", { selector: ".filter-menu summary strong" })).toBeInTheDocument();
  });

  it("shows explicit empty and error states for cost observations", async () => {
    const empty = await renderApp("/cost?benchmark=missing-cell");
    expect(await screen.findByRole("heading", { name: "This filter combination has no costed runs." })).toBeInTheDocument();
    empty.unmount();

    await renderApp("/cost", { costError: new Error("synthetic cost asset failure") });
    expect(await screen.findByRole("heading", { name: "The cost observations could not be loaded." })).toBeInTheDocument();
    expect(screen.getByText("synthetic cost asset failure")).toBeInTheDocument();
  });

  it("shows explicit empty and error states for performance observations", async () => {
    const empty = await renderApp("/performance");
    expect(await screen.findByRole("heading", { name: "The active models have no successful benchmark runs in this cell." })).toBeInTheDocument();
    empty.unmount();

    await renderApp("/performance?model=model%2Fa%3Fx", { runError: new Error("synthetic timing shard failure") });
    expect(await screen.findByRole("heading", { name: "The performance observations could not be loaded." })).toBeInTheDocument();
    expect(screen.getByText("synthetic timing shard failure")).toBeInTheDocument();
  });

  it("recomputes complexity distributions and drills from benchmarks or targets to runs", async () => {
    const benchmarkView = await renderApp("/complexity?model=model%2Fa%3Fx");
    expect(await screen.findByRole("heading", { name: "Benchmark / Target complexity" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Complexity" })).toHaveClass("active");
    expect(screen.getByLabelText("Current complexity selection summary")).toHaveTextContent(/1 model\s*2 runs\s*6\.00 grand mean/);
    expect(screen.getByText("Synthetic benchmark violin")).toBeInTheDocument();
    expect(screen.getByText("Synthetic target violin")).toBeInTheDocument();

    await userEvent.click(screen.getByRole("button", { name: "Synthetic benchmark violin" }));
    expect(await screen.findByRole("heading", { name: "Runs" })).toBeInTheDocument();
    expect(screen.getByText("Bench & One", { selector: ".filter-menu summary strong" })).toBeInTheDocument();
    benchmarkView.unmount();

    await renderApp("/complexity?model=model%2Fa%3Fx");
    await userEvent.click(screen.getByRole("button", { name: "Synthetic target violin" }));
    expect(await screen.findByRole("heading", { name: "Runs" })).toBeInTheDocument();
    expect(screen.getByText("GPU + X", { selector: ".filter-menu summary strong" })).toBeInTheDocument();
  });

  it("shows an explicit empty state for complexity filters without observations", async () => {
    await renderApp("/complexity?benchmark=missing-cell");
    expect(await screen.findByRole("heading", { name: "This filter combination has no scored runs." })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Clear filters" })).toBeInTheDocument();
  });

  it("dismisses an open filter menu on outside pointer input or Escape", async () => {
    const { container } = await renderApp();
    const menu = container.querySelector<HTMLDetailsElement>(".filter-menu")!;
    const summary = menu.querySelector<HTMLElement>("summary")!;

    await userEvent.click(summary);
    expect(menu.open).toBe(true);
    fireEvent.pointerDown(container.querySelector(".view-summary")!);
    expect(menu.open).toBe(false);

    await userEvent.click(summary);
    expect(menu.open).toBe(true);
    fireEvent.keyDown(document, { key: "Escape" });
    expect(menu.open).toBe(false);
    expect(summary).toHaveFocus();
  });

  it("dismisses the About menu on outside pointer input or Escape", async () => {
    const { container } = await renderApp();
    const menu = container.querySelector<HTMLDetailsElement>(".about-menu")!;
    const summary = menu.querySelector<HTMLElement>("summary")!;

    await userEvent.click(summary);
    expect(menu.open).toBe(true);
    fireEvent.pointerDown(container.querySelector(".view-summary")!);
    expect(menu.open).toBe(false);

    await userEvent.click(summary);
    expect(menu.open).toBe(true);
    fireEvent.keyDown(document, { key: "Escape" });
    expect(menu.open).toBe(false);
    expect(summary).toHaveFocus();
  });

  it("presents institutional context and the methodology at navigation level", async () => {
    const { container } = await renderApp();
    const view = within(container);
    expect(view.queryByText("Next", { exact: true })).not.toBeInTheDocument();
    expect(container.querySelector(".nav-performance")).not.toHaveAttribute("title");
    await userEvent.click(view.getByText("About", { selector: "summary" }));
    const aboutPanel = within(container.querySelector(".about-panel")!);
    const groupLink = aboutPanel.getByRole("link", { name: "Distributed and Parallel Systems Research Group" });
    expect(groupLink).toHaveAttribute("href", "https://dps.uibk.ac.at/");
    expect(aboutPanel.getByRole("link", { name: "University of Innsbruck" })).toHaveAttribute("href", "https://www.uibk.ac.at/");
    expect(aboutPanel.getByRole("link", { name: "Citation information" })).toHaveAttribute("href", "/cite");
    expect(aboutPanel.queryByText("Dataset snapshot")).not.toBeInTheDocument();
    expect(aboutPanel.queryByText(/current publication target/)).not.toBeInTheDocument();
    expect(aboutPanel.getByText(/lists the authors and copyable BibTeX/)).toBeInTheDocument();
    await userEvent.click(aboutPanel.getByRole("link", { name: "Methodology" }));
    expect(await view.findByRole("heading", { name: "Background & Methodology" })).toBeInTheDocument();
    expect(view.getByRole("heading", { name: "Agent harnesses" })).toBeInTheDocument();
    expect(view.getByRole("heading", { name: "Five sequential stages" })).toBeInTheDocument();
    expect(view.getByRole("heading", { name: "Recorded local execution system" })).toBeInTheDocument();
    expect(view.getByRole("heading", { name: "Frozen API pricing" })).toBeInTheDocument();
    expect(view.getByText(/Shown API cost is based on API rates/)).toBeInTheDocument();
    expect(view.getByText(/five independent agent invocations were performed/)).toBeInTheDocument();
    expect(view.queryByRole("heading", { name: "Current dataset" })).not.toBeInTheDocument();
    expect(view.queryByText(/derived from the data rather than fixed by the website/)).not.toBeInTheDocument();
    expect(view.getByText("GitHub Copilot CLI", { selector: "h3" })).toBeInTheDocument();
    expect(view.getAllByText("one test GPU", { exact: true })).toHaveLength(2);
    expect(view.getByRole("link", { name: /Experiment harness configuration/ })).toHaveAttribute(
      "href",
      "https://github.com/example/experiment/blob/dddddddddddddddddddddddddddddddddddddddd/experiment.rb",
    );
    expect(view.getByRole("link", { name: /Threshold review/ })).toHaveAttribute("target", "_blank");
    expect(view.getByRole("link", { name: /Cost estimation generator/ })).toHaveAttribute("target", "_blank");
    expect(view.getByRole("link", { name: /Frozen pricing profiles/ })).toHaveAttribute(
      "href",
      "https://github.com/example/artifact/blob/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/analysis/tables/4d_all_models_score_vs_cost.csv",
    );
    const footer = within(container.querySelector(".site-footer")!);
    expect(footer.queryByText(/Client-only/)).not.toBeInTheDocument();
    const snapshot = footer.getByRole("link", { name: /Snapshot aaaaaaaaa/ });
    expect(snapshot).toHaveAttribute("href", "https://github.com/example/artifact/tree/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
    expect(within(snapshot).getByText("2026-08-23 00:00:00 UTC", { selector: "time" })).toHaveAttribute(
      "datetime",
      "2026-08-23T00:00:00Z",
    );
    expect(within(container.querySelector(".primary-nav")!).queryByText(/Snapshot/)).not.toBeInTheDocument();
    expect(footer.getByRole("link", { name: "Distributed and Parallel Systems Research Group" })).toHaveAttribute("href", "https://dps.uibk.ac.at/");
    expect(footer.getByRole("link", { name: "University of Innsbruck" })).toHaveAttribute("href", "https://www.uibk.ac.at/");
  });

  it("provides the published citation, author links, scope note, and copyable BibTeX", async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    Object.defineProperty(navigator, "clipboard", {
      configurable: true,
      value: { writeText },
    });

    await renderApp("/cite");
    expect(screen.getByRole("heading", { name: "Citation" })).toHaveClass("sr-only");
    expect(screen.queryByRole("heading", { name: "Cite this work" })).not.toBeInTheDocument();
    expect(screen.getByText("Please Cite the following paper if you use this work")).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Cite" })).toHaveClass("active");
    expect(screen.getByRole("link", { name: "Peter Thoman" })).toHaveAttribute("href", "https://dps.uibk.ac.at/~petert");
    expect(screen.getByRole("link", { name: "Philipp Gschwandtner" })).toHaveAttribute("href", "https://dps.uibk.ac.at/~philipp");

    const paper = screen.getByRole("link", {
      name: "Evaluating the Parallelization Capabilities of State-of-the-Art Agentic Large Language Models",
    });
    expect(paper).toHaveAttribute("href", "https://link.springer.com/chapter/10.1007/978-3-032-35248-4_2");
    expect(paper).toHaveAttribute("target", "_blank");
    expect(screen.getByLabelText("Citation scope")).toHaveTextContent("extended dataset");
    expect(screen.getByLabelText("Citation scope")).toHaveTextContent("slightly revised methodology");

    await userEvent.click(screen.getByRole("button", { name: /Copy BibTeX/ }));
    expect(writeText).toHaveBeenCalledWith(expect.stringContaining("doi = {10.1007/978-3-032-35248-4_2}"));
    expect(screen.getByRole("button", { name: /Copied/ })).toBeInTheDocument();
    expect(screen.getByText("BibTeX copied to the clipboard.")).toBeInTheDocument();
  });
});
