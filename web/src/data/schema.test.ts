import { describe, expect, it } from "vitest";

import { costDatasetFixture, manifestFixture, runsFixture, scoreCubeFixture, timeDatasetFixture } from "../test/fixtures";
import { costDatasetSchema, datasetManifestSchema, runShardSchema, scoreCubeSchema, timeDatasetSchema } from "./schema";

describe("runtime dataset validation", () => {
  it("retains recorded tree accounting separately from generation termination", () => {
    const run = structuredClone(runsFixture[0]!);
    run.generationUsage = { source: "codex_rollout_unique_thread_requests", accountingScope: "parent_and_descendants", usageComplete: false,
      recordedSessions: 4, recordedRequests: 20, interruptedSessions: 1, recordedTotalTokens: 1000,
      evidenceSha256: "a".repeat(64), evidenceUrl: "https://example.test/usage.jsonl#L1" };
    expect(runShardSchema.parse([run])[0]).toEqual(run);
    expect(() => runShardSchema.parse([{ ...run, generationUsage: { ...run.generationUsage, usageComplete: true } }])).toThrow();
  });
  it("retains external-validation exclusions without requiring a timing correction", () => {
    const run = structuredClone(runsFixture[0]!);
    run.validationStatus = 4;
    run.overallScore = 4;
    run.benchmarkSuccess = null;
    run.benchmarkMedianMs = null;
    run.benchmarkMeasurementsMs = [];
    run.timingFixed = false;
    run.timingCorrection = null;
    run.validationDisposition = { classification: "supplemental_external_validation_failure", reason: "Boundary-case numerical comparison failed." };
    run.archivedBenchmarkEvidenceUrl = "https://example.test/archived.jsonl#L1";
    expect(runShardSchema.parse([run])[0]).toEqual(run);
    expect(() => runShardSchema.parse([{ ...run, validationStatus: 5 }])).toThrow();
    expect(() => runShardSchema.parse([{ ...run, benchmarkSuccess: true }])).toThrow();
    expect(() => runShardSchema.parse([{ ...run, validationDisposition: null }])).toThrow();
  });
  it("preserves partial usage without changing scientific outcomes", () => {
    const run = structuredClone(runsFixture[0]!);
    run.generationTermination = { outcome: "generation_model_terminated", reason: "model_caused_termination", usageComplete: false,
      partialTotalTokens: 110, evidenceSha256: "b".repeat(64), evidenceUrl: "https://example.test/termination.json" };
    expect(runShardSchema.parse([run])[0]).toEqual(run);
    expect(() => runShardSchema.parse([{ ...run, generationTermination: { ...run.generationTermination, usageComplete: true } }])).toThrow();
    expect(() => runShardSchema.parse([{ ...run, generationTermination: { ...run.generationTermination, partialTotalTokens: -1 } }])).toThrow();
    expect(runShardSchema.parse([{ ...run, generationTermination: { ...run.generationTermination, reason: "model_protocol_failure" } }])[0]!.generationTermination?.reason).toBe("model_protocol_failure");
    expect(() => runShardSchema.parse([{ ...run, generationTermination: { ...run.generationTermination, reason: "unknown" } }])).toThrow();
  });
  it("keeps budget timeouts distinct from model-caused termination and scientific outcomes", () => {
    const run = structuredClone(runsFixture[0]!);
    run.generationTermination = { outcome: "generation_timeout", reason: "budget_timeout", usageComplete: false,
      partialTotalTokens: 479884, evidenceSha256: "b".repeat(64), evidenceUrl: "https://example.test/observations.jsonl" };
    expect(runShardSchema.parse([run])[0]).toEqual(run);
    expect(() => runShardSchema.parse([{ ...run, generationTermination: { ...run.generationTermination, reason: "model_caused_termination" } }])).toThrow();
    expect(() => runShardSchema.parse([{ ...run, generationTermination: { ...run.generationTermination, outcome: "generation_model_terminated" } }])).toThrow();
  });
  it("preserves generation recovery without treating unknown wrapper status as success", () => {
    const run = structuredClone(runsFixture[0]!);
    run.generationTimeRecovery = { source: "claude_result_duration_ms", wrapperExitStatusAvailable: false,
      evidenceSha256: "a".repeat(64), evidenceUrl: "https://example.test/recovery.json" };
    expect(runShardSchema.parse([run])[0]).toEqual(run);
    expect(() => runShardSchema.parse([{ ...run, generationTimeSeconds: null }])).toThrow(/recovered generation time/);
    expect(() => runShardSchema.parse([{ ...run, generationTimeRecovery: { ...run.generationTimeRecovery, wrapperExitStatusAvailable: true } }])).toThrow();
    const dataset = structuredClone(timeDatasetFixture);
    dataset.runs[0]!.generationTimeRecovery = run.generationTimeRecovery;
    expect(timeDatasetSchema.parse(dataset)).toEqual(dataset);
    dataset.runs[0]!.generationTimeSeconds = null;
    expect(() => timeDatasetSchema.parse(dataset)).toThrow(/recovered generation time/);
  });
  it("retains the complete correction history and explicit failed revalidation", () => {
    const run = structuredClone(runsFixture[1]!);
    run.timingCorrection!.intermediateSources = [run.timingCorrection!.originalSource];
    run.originalValidationEvidenceUrl = run.validationEvidenceUrl;
    expect(runShardSchema.parse([run])[0]).toEqual(run);
    run.validationDisposition = { classification: "pre_existing_correctness_failure", reason: "Independent review confirms a pre-existing race." };
    expect(() => runShardSchema.parse([run])).toThrow();
    run.validationStatus = 4;
    run.overallScore = 4;
    run.benchmarkSuccess = null;
    run.benchmarkMedianMs = null;
    run.benchmarkMeasurementsMs = [];
    expect(runShardSchema.parse([run])[0]).toEqual(run);
  });
  it("preserves per-profile dates and requires the dataset date to be their maximum", () => {
    const dataset = structuredClone(costDatasetFixture);
    dataset.pricingAsOf = "2026-09-29";
    dataset.profiles.push({ ...dataset.profiles[0]!, id: "new-profile", pricingAsOf: "2026-09-29" });
    expect(() => costDatasetSchema.parse(dataset)).not.toThrow();
    expect(() => costDatasetSchema.parse({ ...dataset, pricingAsOf: "2026-08-22" })).toThrow();
    expect(() => costDatasetSchema.parse({ ...dataset, pricingAsOf: "2026-09-30" })).toThrow();
  });
  it("accepts the stable public interfaces", () => {
    expect(datasetManifestSchema.parse(manifestFixture)).toEqual(manifestFixture);
    expect(scoreCubeSchema.parse(scoreCubeFixture)).toEqual(scoreCubeFixture);
    expect(runShardSchema.parse(runsFixture)).toEqual(runsFixture);
    expect(costDatasetSchema.parse(costDatasetFixture)).toEqual(costDatasetFixture);
  });

  it("rejects malformed performance metrics and provenance", () => {
    expect(() => runShardSchema.parse([{ ...runsFixture[1], benchmarkMedianMs: -1 }])).toThrow();
    expect(() => runShardSchema.parse([{ ...runsFixture[1], sourceUrl: "relative/path" }])).toThrow();
    expect(() => runShardSchema.parse([{ ...runsFixture[0], implementationAnalysisMarkdown: "" }])).toThrow();
    expect(() => runShardSchema.parse([{ ...runsFixture[0], implementationAnalysisMarkdown: undefined }])).toThrow();
    expect(() => runShardSchema.parse([{ ...runsFixture[1], timingFixed: false }])).toThrow();
    expect(() => runShardSchema.parse([{ ...runsFixture[1], sourceUrl: runsFixture[1]!.timingCorrection!.originalSource.url }])).toThrow();
    expect(() => datasetManifestSchema.parse({
      ...manifestFixture,
      models: [{ ...manifestFixture.models[0], invocation: { ...manifestFixture.models[0]!.invocation!, harnessId: "" } }],
    })).toThrow();
    expect(() => costDatasetSchema.parse({
      ...costDatasetFixture,
      aliases: { "model/a?x": "missing-profile" },
    })).toThrow();
    expect(() => costDatasetSchema.parse({ ...costDatasetFixture, sourceDigest: "not-a-digest" })).toThrow();
    expect(() => costDatasetSchema.parse({
      ...costDatasetFixture,
      runs: [{ ...costDatasetFixture.runs[0], cachedInputTokens: 101 }],
    })).toThrow();
    expect(() => datasetManifestSchema.parse({ ...manifestFixture, defaultModelSetId: "missing" })).toThrow();
    expect(() => datasetManifestSchema.parse({
      ...manifestFixture,
      defaultPerformanceCell: { benchmarkId: "missing-cell", backendId: "cpu" },
    })).toThrow();
    expect(() => datasetManifestSchema.parse({
      ...manifestFixture,
      modelSets: [{ ...manifestFixture.modelSets[0], modelIds: ["missing-model"] }],
    })).toThrow();
  });
});
