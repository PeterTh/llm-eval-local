import { createHash } from "node:crypto";
import { describe, expect, it } from "vitest";
import { generationTerminationPath, generationTimeoutReceiptPaths, parseGenerationTermination } from "./generation-termination-data";

const id = "qtclustering_deepseek-v4.1-flash-oc-high_hybrid_r5";
const batch = "20261019-134042";
const receipt = { schema_version: 1, run_id: id, session_id: "session", approved_by: "user",
  decision: "retain_original_without_restart", reason: "model_caused_termination", usage_complete: false,
  native_process_receipt_available: false };
const counts = { input_tokens: 100, cached_input_tokens: 80, cache_write_input_tokens: 0,
  output_tokens: 10, reasoning_output_tokens: 7, total_tokens: 110 };
function fixture(extra: Record<string, unknown> = {}) {
  const bytes = JSON.stringify({ ...receipt, ...extra });
  return { bytes, row: { source_batch: batch, token_usage_complete: "false", generation_outcome: "generation_model_terminated",
    generation_failure_reason: "model_caused_termination", token_usage_session_id: "session", token_usage_source: "opencode_native_step_finish",
    partial_token_counts: JSON.stringify(counts), termination_record_sha256: createHash("sha256").update(bytes).digest("hex") } };
}
const url = "https://example.test/termination.json";

describe("generation budget timeout evidence", () => {
  const timeoutId = "qtclustering_muse-ember-1.1-oc-medium_omp_r2";
  function timeoutFixture(nativeExtra: Record<string, unknown> = {}, wrapperExtra: Record<string, unknown> = {},
    observationExtra: Record<string, unknown> = {}) {
    const process = {
      nativeBytes: JSON.stringify({ exit_status: 124, term_signal: null, timeout_seconds: 14400, cli_wall_seconds: 14400.004,
        generation_started_at: "2026-12-11T18:57:05.644375Z", generation_finished_at: "2026-12-11T22:57:05.648268Z", ...nativeExtra }),
      wrapperBytes: JSON.stringify({ exit_status: 124, term_signal: null, timeout_seconds: 14400, success: false, ...wrapperExtra }),
    };
    const observation = { id: timeoutId, session_id: "session", outcome: "generation_timeout", usage_complete: false,
      usage_source: "opencode_native_step_finish", token_counts: counts, raw_total_seconds: 14404.73,
      sha256: { "opencode-process.txt": createHash("sha256").update(process.nativeBytes).digest("hex"),
        "process-status.txt": createHash("sha256").update(process.wrapperBytes).digest("hex") }, ...observationExtra };
    const row = { source_batch: "20261210-142124", token_usage_complete: "false", generation_outcome: "generation_timeout",
      token_usage_session_id: "session", token_usage_source: "opencode_native_step_finish", partial_token_counts: JSON.stringify(counts) };
    return { row, process, bytes: JSON.stringify(observation) + "\n" };
  }
  it("retains a real timeout without inventing a model-termination approval or full cost", () => {
    const { row, bytes, process } = timeoutFixture();
    expect(generationTerminationPath(row, timeoutId)).toBe("batches/20261210-142124/generation/observations.jsonl");
    expect(generationTimeoutReceiptPaths(row, timeoutId)).toEqual({
      native: `batches/20261210-142124/generation/timeouts/${timeoutId}/opencode-process.json`,
      wrapper: `batches/20261210-142124/generation/timeouts/${timeoutId}/process-status.json`,
    });
    expect(parseGenerationTermination(row, timeoutId, bytes, url, process)).toEqual({
      outcome: "generation_timeout", reason: "budget_timeout", usageComplete: false, partialTotalTokens: 110,
      evidenceSha256: createHash("sha256").update(bytes).digest("hex"), evidenceUrl: url,
    });
  });
  it("requires both native receipts and rejects mismatched or duplicate observations", () => {
    const { row, bytes, process } = timeoutFixture();
    expect(() => parseGenerationTermination(row, timeoutId, bytes, url)).toThrow(/Missing/);
    for (const key of ["nativeBytes", "wrapperBytes"] as const) {
      expect(() => parseGenerationTermination(row, timeoutId, bytes, url, { ...process, [key]: process[key] + " " })).toThrow(/provenance/);
    }
    expect(() => parseGenerationTermination(row, timeoutId, bytes + bytes, url, process)).toThrow(/observation/);
    expect(() => parseGenerationTermination(row, timeoutId, "", url, process)).toThrow(/observation/);
    expect(() => parseGenerationTermination({ ...row, token_usage_session_id: "another" }, timeoutId, bytes, url, process)).toThrow(/observation/);
    expect(() => parseGenerationTermination({ ...row, partial_token_counts: JSON.stringify({ ...counts, input_tokens: 101, total_tokens: 111 }) }, timeoutId, bytes, url, process)).toThrow(/observation/);
    for (const extra of [{ total_tokens: "110" }, { generation_failure_reason: "model_caused_termination" }, { termination_record_sha256: "a".repeat(64) }]) {
      expect(() => generationTerminationPath({ ...row, ...extra }, timeoutId)).toThrow(/presented as complete/);
    }
    expect(() => generationTimeoutReceiptPaths({ ...row, source_batch: "../escape" }, timeoutId)).toThrow(/Unsafe/);
  });
  it.each([{ exit_status: 0 }, { term_signal: 9 }, { timeout_seconds: 3600 }, { cli_wall_seconds: 14399 },
    { cli_wall_seconds: null }, { generation_finished_at: "invalid" }, { generation_started_at: "2026-12-11T19:00:00Z" }])
    ("rejects a native timeout receipt with inconsistent status or clock: %j", (extra) => {
      const { row, bytes, process } = timeoutFixture(extra);
      expect(() => parseGenerationTermination(row, timeoutId, bytes, url, process)).toThrow(/process receipt/);
    });
  it.each([{ success: true }, { exit_status: 0 }, { term_signal: 15 }, { timeout_seconds: 3600 }])
    ("rejects an inconsistent wrapper receipt: %j", (extra) => {
      const { row, bytes, process } = timeoutFixture({}, extra);
      expect(() => parseGenerationTermination(row, timeoutId, bytes, url, process)).toThrow(/process receipt/);
    });
  it.each([{ outcome: "completed" }, { usage_complete: true }, { session_id: "another" }, { token_counts: {} },
    { usage_source: "unknown" }, { generation_failure_reason: "model_caused_termination" }])
    ("rejects conflicting timeout observations: %j", (extra) => {
      const { row, bytes, process } = timeoutFixture({}, {}, extra);
      expect(() => parseGenerationTermination(row, timeoutId, bytes, url, process)).toThrow(/observation/);
    });
});

describe("generation termination evidence", () => {
  it("does not reinterpret legacy or complete usage", () => {
    expect(generationTerminationPath({}, "legacy")).toBeNull();
    expect(generationTerminationPath({ token_usage_complete: "true", generation_outcome: "completed" }, "complete")).toBeNull();
  });
  it("retains a lower bound and the approved original-attempt evidence", () => {
    const { row, bytes } = fixture();
    expect(generationTerminationPath(row, id)).toBe(`batches/${batch}/generation/terminations/${id}.json`);
    expect(parseGenerationTermination(row, id, bytes, url)).toEqual({ outcome: "generation_model_terminated", reason: "model_caused_termination", usageComplete: false,
      partialTotalTokens: 110, evidenceSha256: row.termination_record_sha256, evidenceUrl: url });
  });
  it("rejects complete cost fields, missing flags, unsafe paths and changed receipts", () => {
    const { row, bytes } = fixture();
    for (const field of ["input_tokens", "cached_tokens", "output_tokens", "total_tokens", "reasoning_output_tokens", "cache_write_input_tokens"]) {
      expect(() => generationTerminationPath({ ...row, [field]: "0" }, id)).toThrow(/presented as complete/);
    }
    expect(() => generationTerminationPath({ ...row, token_usage_complete: "true" }, id)).toThrow(/Unflagged/);
    expect(() => generationTerminationPath({ ...row, token_usage_complete: "unknown" }, id)).toThrow(/completeness/);
    expect(() => generationTerminationPath({ ...row, source_batch: "../escape" }, id)).toThrow(/Unsafe/);
    expect(() => parseGenerationTermination(row, id, bytes + " ", url)).toThrow(/provenance/);
    expect(() => parseGenerationTermination({ ...row, partial_token_counts: JSON.stringify({ ...counts, total_tokens: 111 }) }, id, bytes, url)).toThrow(/partial/);
    expect(() => parseGenerationTermination({ ...row, partial_token_counts: JSON.stringify({ ...counts, cached_input_tokens: 101 }) }, id, bytes, url)).toThrow(/partial/);
  });
  it.each([{ run_id: "another" }, { session_id: "another" }, { approved_by: "automatic" },
    { usage_complete: true }, { native_process_receipt_available: true }])("rejects inconsistent receipts: %j", (extra) => {
    const { row, bytes } = fixture(extra);
    expect(() => parseGenerationTermination(row, id, bytes, url)).toThrow(/receipt/);
  });

  const protocolId = "matmul_beam-1.0-oc-medium_mpi_r3";
  function protocolFixture(extra: Record<string, unknown> = {}) {
    const { row, bytes } = fixture({ run_id: protocolId, schema_version: 2, reason: "model_protocol_failure", native_process_receipt_available: true,
      incident_sha256: "b".repeat(64), metadata_sha256: { "opencode-process.txt": "c".repeat(64) },
      terminal_message_id: "msg_example", protocol_tool_part_id: "prt_example",
      terminal_error: { name: "APIError", data: { statusCode: 400, isRetryable: false, message: "[prompt_rendering_failed]" } }, ...extra });
    return { row: { ...row, source_batch: "20261025-170121", model: "beam-1.0-oc-medium", generation_failure_reason: "model_protocol_failure" }, bytes };
  }

  it("retains an approved protocol failure with its native process receipt", () => {
    const { row, bytes } = protocolFixture();
    expect(generationTerminationPath(row, protocolId)).toBe(`batches/20261025-170121/generation/terminations/${protocolId}.json`);
    expect(parseGenerationTermination(row, protocolId, bytes, url)).toMatchObject({ reason: "model_protocol_failure",
      outcome: "generation_model_terminated", usageComplete: false, partialTotalTokens: 110 });
    expect(() => parseGenerationTermination({ ...row, generation_failure_reason: "model_caused_termination" }, protocolId, bytes, url)).toThrow(/receipt/);
    expect(() => parseGenerationTermination({ ...row, model: "deepseek-v4.1-flash-oc-high" }, protocolId, bytes, url)).toThrow(/receipt/);
    expect(() => generationTerminationPath({ ...row, generation_failure_reason: "unknown" }, protocolId)).toThrow();
    expect(() => generationTerminationPath({ ...row, total_tokens: "110" }, protocolId)).toThrow(/presented as complete/);
  });

  it.each([{ schema_version: 1 }, { native_process_receipt_available: false }, { metadata_sha256: {} },
    { terminal_message_id: "" }, { protocol_tool_part_id: "" }, { incident_sha256: "invalid" },
    { terminal_error: { name: "APIError", data: { statusCode: 429, isRetryable: true, message: "[prompt_rendering_failed]" } } }])
    ("rejects unsupported protocol failure receipts: %j", (extra) => {
      const { row, bytes } = protocolFixture(extra);
      expect(() => parseGenerationTermination(row, protocolId, bytes, url)).toThrow(/receipt/);
    });
});
