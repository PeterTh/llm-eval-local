import { createHash } from "node:crypto";
import type { GenerationTermination, GenerationUsage } from "../src/data/types";
import { TREE_USAGE_SOURCE } from "./generation-usage-data";

type Row = Record<string, string | undefined>;
const fullFields = ["input_tokens", "cached_tokens", "output_tokens", "total_tokens", "reasoning_output_tokens", "cache_write_input_tokens"];
const partialFields = ["input_tokens", "cached_input_tokens", "cache_write_input_tokens", "output_tokens", "reasoning_output_tokens", "total_tokens"];
const terminationReasons = ["model_caused_termination", "model_protocol_failure"];
export interface TimeoutProcessEvidence { nativeBytes: string; wrapperBytes: string }

export function generationTerminationPath(row: Row, runId: string, treeUsage?: GenerationUsage): string | null {
  if (row.token_usage_source === TREE_USAGE_SOURCE) {
    if (!treeUsage || row.token_usage_complete !== String(treeUsage.usageComplete)) {
      throw new Error(`Native tree usage requires bound evidence: ${runId}`);
    }
    return null; // Interrupted child requests are not whole-generation failures.
  }
  const flag = row.token_usage_complete ?? "";
  if (!["", "true", "false"].includes(flag)) throw new Error(`Invalid usage completeness: ${runId}`);
  if (flag !== "false") {
    if (row.partial_token_counts || row.generation_failure_reason || row.termination_record_sha256
      || !["", "completed"].includes(row.generation_outcome ?? "")) {
      throw new Error(`Unflagged generation termination: ${runId}`);
    }
    return null;
  }
  if (!/^\d{8}-\d{6}$/.test(row.source_batch ?? "") || !/^[a-zA-Z0-9_.-]+$/.test(runId)) {
    throw new Error(`Unsafe generation termination identity: ${runId}`);
  }
  const timeout = row.generation_outcome === "generation_timeout";
  if ((!timeout && (row.generation_outcome !== "generation_model_terminated" || !terminationReasons.includes(row.generation_failure_reason ?? "")))
    || (timeout && Boolean(row.generation_failure_reason || row.termination_record_sha256))
    || row.token_usage_source !== "opencode_native_step_finish" || fullFields.some((field) => Boolean(row[field]))) {
    throw new Error(`Incomplete generation usage presented as complete: ${runId}`);
  }
  return timeout ? `batches/${row.source_batch}/generation/observations.jsonl`
    : `batches/${row.source_batch}/generation/terminations/${runId}.json`;
}

export function generationTimeoutReceiptPaths(row: Row, runId: string): { native: string; wrapper: string } {
  if (generationTerminationPath(row, runId) === null || row.generation_outcome !== "generation_timeout") {
    throw new Error(`Unexpected generation timeout: ${runId}`);
  }
  const base = `batches/${row.source_batch}/generation/timeouts/${runId}`;
  return { native: `${base}/opencode-process.json`, wrapper: `${base}/process-status.json` };
}

function partialTokenCounts(row: Row, runId: string): Record<string, number> {
  const counts: Record<string, number> = JSON.parse(row.partial_token_counts ?? "null");
  if (!counts || partialFields.some((field) => !Number.isSafeInteger(counts[field]) || counts[field]! < 0)
    || counts.input_tokens! < counts.cached_input_tokens! + counts.cache_write_input_tokens!
    || counts.output_tokens! < counts.reasoning_output_tokens!
    || counts.total_tokens! !== counts.input_tokens! + counts.output_tokens! || counts.total_tokens! <= 0) {
    throw new Error(`Invalid partial generation counters: ${runId}`);
  }
  return counts;
}

function parseGenerationTimeout(row: Row, runId: string, bytes: string, evidenceUrl: string,
  process: TimeoutProcessEvidence | undefined): GenerationTermination {
  if (!process) throw new Error(`Missing generation timeout process evidence: ${runId}`);
  const matches = bytes.split(/\r?\n/).filter((line) => line.trim()).map((line) => JSON.parse(line))
    .filter((entry) => entry.id === runId);
  const observation = matches[0];
  const counts = partialTokenCounts(row, runId);
  if (matches.length !== 1 || observation.outcome !== "generation_timeout" || observation.usage_complete !== false
    || observation.session_id !== row.token_usage_session_id || !observation.session_id
    || observation.usage_source !== row.token_usage_source || observation.generation_failure_reason != null
    || observation.termination_record_sha256 != null
    || partialFields.some((field) => observation.token_counts?.[field] !== counts[field])) {
    throw new Error(`Generation timeout observation mismatch: ${runId}`);
  }
  for (const [name, content] of [["opencode-process.txt", process.nativeBytes], ["process-status.txt", process.wrapperBytes]]) {
    if (createHash("sha256").update(content!).digest("hex") !== observation.sha256?.[name!]) {
      throw new Error(`Generation timeout provenance mismatch: ${runId}/${name}`);
    }
  }
  const native = JSON.parse(process.nativeBytes);
  const wrapper = JSON.parse(process.wrapperBytes);
  const elapsed = native.cli_wall_seconds;
  const recordedElapsed = (Date.parse(native.generation_finished_at) - Date.parse(native.generation_started_at)) / 1000;
  if (![native, wrapper].every((entry) => entry.exit_status === 124 && entry.term_signal === null && entry.timeout_seconds === 14_400)
    || wrapper.success !== false || !Number.isFinite(elapsed) || elapsed < 14_400
    || !Number.isFinite(observation.raw_total_seconds) || observation.raw_total_seconds < elapsed
    || !Number.isFinite(recordedElapsed) || Math.abs(recordedElapsed - elapsed) >= 0.001) {
    throw new Error(`Generation timeout process receipt mismatch: ${runId}`);
  }
  return { outcome: "generation_timeout", reason: "budget_timeout", usageComplete: false, partialTotalTokens: counts.total_tokens!,
    evidenceSha256: createHash("sha256").update(bytes).digest("hex"), evidenceUrl };
}

export function parseGenerationTermination(row: Row, runId: string, bytes: string, evidenceUrl: string,
  timeoutProcess?: TimeoutProcessEvidence): GenerationTermination {
  if (generationTerminationPath(row, runId) === null) throw new Error(`Unexpected termination receipt: ${runId}`);
  if (row.generation_outcome === "generation_timeout") return parseGenerationTimeout(row, runId, bytes, evidenceUrl, timeoutProcess);
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  if (!/^[0-9a-f]{64}$/.test(row.termination_record_sha256 ?? "") || sha256 !== row.termination_record_sha256) {
    throw new Error(`Generation termination provenance mismatch: ${runId}`);
  }
  const receipt = JSON.parse(bytes);
  const legacyTermination = receipt.schema_version === 1 && receipt.reason === "model_caused_termination"
    && receipt.native_process_receipt_available === false;
  const protocolFailure = receipt.schema_version === 2 && receipt.reason === "model_protocol_failure"
    && row.model === "beam-1.0-oc-medium" && receipt.native_process_receipt_available === true
    && /^[0-9a-f]{64}$/.test(receipt.metadata_sha256?.["opencode-process.txt"] ?? "")
    && /^[0-9a-f]{64}$/.test(receipt.incident_sha256 ?? "")
    && /^msg_[A-Za-z0-9]+$/.test(receipt.terminal_message_id ?? "")
    && /^prt_[A-Za-z0-9]+$/.test(receipt.protocol_tool_part_id ?? "")
    && receipt.terminal_error?.name === "APIError" && receipt.terminal_error?.data?.statusCode === 400
    && receipt.terminal_error?.data?.isRetryable === false
    && String(receipt.terminal_error?.data?.message ?? "").includes("[prompt_rendering_failed]");
  if (receipt.run_id !== runId || receipt.session_id !== row.token_usage_session_id
    || receipt.approved_by !== "user" || receipt.decision !== "retain_original_without_restart"
    || receipt.reason !== row.generation_failure_reason || receipt.usage_complete !== false
    || (!legacyTermination && !protocolFailure)) {
    throw new Error(`Generation termination receipt mismatch: ${runId}`);
  }
  const counts = partialTokenCounts(row, runId);
  return { outcome: "generation_model_terminated", reason: receipt.reason, usageComplete: false, partialTotalTokens: counts.total_tokens!,
    evidenceSha256: sha256, evidenceUrl };
}
