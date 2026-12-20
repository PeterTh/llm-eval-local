"""Plot mean score against a current-price API cost estimate for all models."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
from pathlib import Path

import matplotlib

matplotlib.use("Agg")

import matplotlib.font_manager as font_manager
import matplotlib.pyplot as plt
from matplotlib.ticker import FixedLocator, FuncFormatter
import numpy as np
import pandas as pd

from context_token_cost import context_run_cost, load_context_usage
from codex_tree_cost import verify_recorded_tree_row


REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_INPUT = REPOSITORY_ROOT / "release" / "scored_results.csv"
DEFAULT_FIGURE = REPOSITORY_ROOT / "analysis" / "figures" / "4d_all_models_score_vs_cost.pdf"
DEFAULT_TABLE = REPOSITORY_ROOT / "analysis" / "tables" / "4d_all_models_score_vs_cost.csv"

PRICING_AS_OF = "2026-08-22"
OPENROUTER_CATALOG_URL = "https://openrouter.ai/api/v1/models"
FIXED_PDF_TIMESTAMP = datetime(2026, 8, 22, tzinfo=timezone.utc)
PRICING_SELECTION_POLICY = (
    "lowest estimated cost among live non-batch OpenRouter endpoints for the "
    "observed token mix; cached tokens use the input rate when no cache-read "
    "rate is listed"
)

# Non-batch API prices in USD per million tokens. For each model, the selected
# rate is the live OpenRouter endpoint that minimizes estimated cost for that
# model's observed token mix. Flex endpoints are eligible. Gemini 3 Pro Preview
# is no longer present in the live catalog; its last OpenRouter rate is combined
# with a current public source for the cached-input rate.
MODELS = {
    "deepseek-v4.1-flash-1214-oc-high": {
        "label": "DeepSeek V4.1 Flash 1214 High (OpenCode)", "color": "#2c70a3", "marker": "^",
        "pricing_as_of": "2026-12-18", "pricing_model_id": "deepseek/deepseek-v4.1-flash-1214",
        "input_price": 0.035, "cached_input_price": 0.001, "output_price": 0.22,
        "pricing_provider": "ModelRun", "pricing_provider_tag": "modelrun/fp4", "pricing_quantization": "fp4",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/deepseek/deepseek-v4.1-flash-1214/endpoints",
        "pricing_source_url": "https://openrouter.ai/deepseek/deepseek-v4.1-flash-1214",
        "secondary_pricing_source_url": "https://opencode.ai/inference/go/v1/models",
        "pricing_selection_policy": "Cheapest live non-batch endpoint for the 1214 edition and the observed token mix, with sufficient context and output limits for all requests.",
        "pricing_match_note": "The OpenCode Go catalog and the comparison endpoint identify the December 14 edition. ModelRun FP4 is a price reference, not the measured serving configuration or subscription bill.",
        "cost_method": "Exact native OpenCode request counters including compaction. Input includes cache; output includes reasoning. Flat context pricing, no cache writes.",
    },
    "muse-ember-1.1-oc-medium": {
        "label": "Muse Ember 1.1 Medium (OpenCode)", "color": "#b66c20", "marker": "^",
        "pricing_as_of": "2026-12-13", "pricing_model_id": "meta/muse-ember-1.1",
        "input_price": 0.07, "cached_input_price": 0.002, "output_price": 0.35,
        "pricing_provider": "Meta", "pricing_provider_tag": "meta/standard", "pricing_quantization": "unknown",
        "pricing_source_kind": "official Meta model pricing and release announcement",
        "pricing_selection_policy": "Published regular non-batch Meta API rates; temporary zero-price promotions excluded. OpenRouter listed no endpoints at retrieval. Historical profile rates remain frozen.",
        "pricing_catalog_url": "https://openrouter.ai/api/v1/models/meta/muse-ember-1.1/endpoints",
        "pricing_endpoint_url": "https://dev.meta.ai/models/muse-ember",
        "pricing_source_url": "https://dev.meta.ai/models/muse-ember",
        "secondary_pricing_source_url": "https://dev.meta.ai/resources/blog/build-with-muse-ember-1-1",
        "pricing_match_note": "Muse Ember 1.1 family; evaluated through the temporary free OpenCode Go alias. Direct API and Go serving configurations are not established to be identical. API-rate comparison, not subscription billing.",
        "cost_method": "Exact native OpenCode request counters, including compaction; cache is included in input and reasoning in output. Flat context pricing, zero cache writes. One genuine task-budget timeout has partial usage and is excluded from full-task costs, but retained in validation and scores.",
    },
    "gpt-6.3-astra-medium": {
        "label": "GPT-6.3 Astra Medium", "color": "#933873", "marker": "D",
        "pricing_as_of": "2026-12-20", "pricing_model_id": "openai/gpt-6.3-astra",
        "input_price": 8.0, "cached_input_price": 0.4, "output_price": 40.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/standard", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model and pricing documentation",
        "pricing_selection_policy": "Standard pricing; excludes Batch and the delayed background tier; rates frozen per model",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.3-astra",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.3-astra",
        "secondary_pricing_source_url": "https://developers.openai.com/api/docs/pricing",
        "cost_method": "Exact native Codex counters; cache is included in input and reasoning in output. All 4,835 requests below 272,000 input tokens; cache writes zero. API-rate comparison, not subscription billing.",
    },
    "gpt-6.2-astra-medium": {
        "label": "GPT-6.2 Astra Medium", "color": "#275c67", "marker": "s",
        "pricing_as_of": "2026-11-25", "pricing_model_id": "openai/gpt-6.2-astra",
        "input_price": 8.0, "cached_input_price": 0.4, "output_price": 40.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/standard", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model and pricing documentation",
        "pricing_selection_policy": "Standard pricing; excludes Batch and the delayed background tier; rates frozen per model",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.2-astra",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.2-astra",
        "secondary_pricing_source_url": "https://developers.openai.com/api/docs/pricing",
        "cost_method": "Exact native Codex counters; cache is included in input and reasoning in output. All 3,822 requests below 272,000 input tokens; cache writes zero. API-rate comparison, not subscription billing.",
    },
    "gpt-6.2-sol-medium": {
        "label": "GPT-6.2 Sol Medium", "color": "#86a94e", "marker": "s",
        "pricing_as_of": "2026-11-25", "pricing_model_id": "openai/gpt-6.2-sol",
        "input_price": 2.0, "cached_input_price": 0.1, "output_price": 10.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/standard", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model and pricing documentation",
        "pricing_selection_policy": "Standard pricing; excludes Batch and the delayed background tier; rates frozen per model",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.2-sol",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.2-sol",
        "secondary_pricing_source_url": "https://developers.openai.com/api/docs/pricing",
        "cost_method": "Exact native Codex counters; cache is included in input and reasoning in output. All 7,398 requests below 272,000 input tokens; cache writes zero. API-rate comparison, not subscription billing.",
    },
    "claude-fable-5.1-cc-medium": {
        "label": "Fable 5.1 Medium", "color": "#903820", "marker": "P",
        "pricing_as_of": "2026-11-07", "pricing_model_id": "anthropic/claude-fable-5.1",
        "input_price": 10.0, "cached_input_price": 0.25, "output_price": 50.0,
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_selection_policy": "componentwise lowest live non-batch rates, tied across four providers; no context tiers",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-fable-5.1/endpoints",
        "pricing_source_url": "https://platform.claude.com/docs/en/models/fable-5-1/overview",
        "cost_method": "Native cumulative token counts for accepted generation attempts; cache creation at ordinary input rates. Normalized API-price comparison, not subscription billing. Failed provider attempts have no retained token counters.",
    },
    "gpt-6.1-terra-ultra": {
        "label": "GPT-6.1 Terra Ultra", "color": "#579c82", "marker": "*",
        "pricing_as_of": "2026-10-28", "pricing_model_id": "openai/gpt-6.1-terra",
        "input_price": 0.5, "cached_input_price": 0.025, "output_price": 2.5,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI pricing and live OpenRouter endpoint comparison",
        "pricing_selection_policy": "componentwise lowest live non-batch rates in both request-context tiers (Flex); rates frozen per model, shared with Terra medium and xhigh",
        "pricing_catalog_url": "https://openrouter.ai/api/v1/models/openai/gpt-6.1-terra/endpoints",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.1-terra",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.1-terra",
        "secondary_pricing_source_url": "https://developers.openai.com/api/docs/pricing",
        "recorded_native_tree_usage": True,
        "cost_method": "Recorded native Codex requests summed across parent and child sessions. Interrupted requests may have unrecorded usage: affected token/cost totals are lower bounds, not complete billing coverage. All 18,126 recorded requests are below 272,000 input tokens; cache writes explicitly zero. API-rate comparison, not subscription billing.",
    },
    "beam-1.0-oc-medium": {
        "label": "Beam 1.0 Medium (OpenCode)", "color": "#9b64ad", "marker": "^",
        "pricing_as_of": "2026-10-30", "pricing_model_id": "reflection/beam-1.0-501b-a23b",
        "input_price": 0.25, "cached_input_price": 0.05, "output_price": 1.0,
        "pricing_provider": "Nebius", "pricing_provider_tag": "nebius/fp4", "pricing_quantization": "fp4",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/reflection/beam-1.0-501b-a23b/endpoints",
        "pricing_source_url": "https://openrouter.ai/reflection/beam-1.0-501b-a23b",
        "secondary_pricing_source_url": "https://reflection.ai/beam-model-card",
        "pricing_match_note": "Beam 1.0 family; pricing endpoint declares 20261016/FP4, while the evaluated Go alias is unversioned. Serving configurations are not established to be identical. API-rate comparison, not Go promotional billing.",
        "cost_method": "Exact native OpenCode request counters; cache is included in input and reasoning in output. Flat context pricing. The protocol-terminated session has incomplete usage and is excluded from full-task costs, but retained in scores.",
    },
    "gpt-6.1-terra-xhigh": {
        "label": "GPT-6.1 Terra XHigh", "color": "#579c82", "marker": "D",
        "pricing_as_of": "2026-10-28", "pricing_model_id": "openai/gpt-6.1-terra",
        "input_price": 0.5, "cached_input_price": 0.025, "output_price": 2.5,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI pricing and live OpenRouter endpoint comparison",
        "pricing_selection_policy": "componentwise lowest live non-batch rates in both request-context tiers (Flex); rates frozen per model, shared with Terra medium",
        "pricing_catalog_url": "https://openrouter.ai/api/v1/models/openai/gpt-6.1-terra/endpoints",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.1-terra",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.1-terra",
        "secondary_pricing_source_url": "https://developers.openai.com/api/docs/pricing",
        "cost_method": "Exact native Codex counters; cache is included in input and reasoning in output. All 4,382 requests below the 272,000-input-token long-context threshold; cache writes explicitly zero. API-rate comparison, not subscription billing.",
    },
    "gpt-6.1-terra-medium": {
        "label": "GPT-6.1 Terra Medium", "color": "#579c82", "marker": "s",
        "pricing_as_of": "2026-10-28", "pricing_model_id": "openai/gpt-6.1-terra",
        "input_price": 0.5, "cached_input_price": 0.025, "output_price": 2.5,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI pricing and live OpenRouter endpoint comparison",
        "pricing_selection_policy": "componentwise lowest live non-batch rates in both request-context tiers (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://openrouter.ai/api/v1/models/openai/gpt-6.1-terra/endpoints",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.1-terra",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.1-terra",
        "secondary_pricing_source_url": "https://developers.openai.com/api/docs/pricing",
        "cost_method": "Exact native Codex counters; cache is included in input and reasoning in output. All 2,583 requests below the 272,000-input-token long-context threshold; cache writes explicitly zero. API-rate comparison, not subscription billing.",
    },
    "claude-haiku-5.5-oc-medium": {
        "label": "Haiku 5.5 Medium (OpenCode)", "color": "#dd9b45", "marker": "^",
        "pricing_as_of": "2026-10-28", "pricing_model_id": "anthropic/claude-haiku-5.5",
        "input_price": 0.1, "cached_input_price": 0.01, "output_price": 0.5,
        "context_threshold_tokens": 100_000,
        "long_input_price": 0.5, "long_cached_input_price": 0.05, "long_output_price": 2.5,
        "context_usage_path": "batches/20261025-170040/generation/pricing/context-usage.jsonl",
        "context_source_commit": "24648e59045c3e8d7280119627a7bccde1da4f2f",
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_selection_policy": "lowest live non-batch rates in both request-context tiers; historical profiles unchanged",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-haiku-5.5/endpoints",
        "pricing_source_url": "https://platform.claude.com/docs/en/models/haiku-5-5/overview",
        "secondary_pricing_source_url": "https://platform.claude.com/docs/en/about-claude/pricing#long-context-pricing",
        "cost_method": "Exact native OpenCode per-request input/output counters priced by request-context band; cache creation at ordinary input rates. API-rate comparison, not subscription billing.",
    },
    "deepseek-v4.1-flash-oc-high": {
        "label": "DeepSeek V4.1 Flash High (OpenCode)", "color": "#4265c4", "marker": "^",
        "pricing_as_of": "2026-10-24", "pricing_model_id": "deepseek/deepseek-v4.1-flash",
        "input_price": 0.0537, "cached_input_price": 0.001074, "output_price": 0.2148,
        "pricing_provider": "Baidu", "pricing_provider_tag": "baidu/fp8", "pricing_quantization": "fp8",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/deepseek/deepseek-v4.1-flash/endpoints",
        "pricing_source_url": "https://openrouter.ai/deepseek/deepseek-v4.1-flash",
        "secondary_pricing_source_url": "https://api-docs.deepseek.com/quick_start/pricing/",
        "pricing_match_note": "V4.1 Flash family; pricing endpoint declares 20260910/FP8, while the evaluated Go alias is not an immutable weight snapshot. Different serving configuration, not observed Go billing.",
        "cost_method": "Exact native OpenCode request counters; cache is included in input and reasoning in output. Three model-terminated sessions have incomplete usage and are excluded from full-task costs, but retained in scores.",
    },
    "gpt-6-luna-oc-medium": {
        "label": "GPT-6 Luna Medium (OpenCode)", "color": "#73a942", "marker": "^",
        "pricing_as_of": "2026-10-19", "pricing_model_id": "openai/gpt-6-luna",
        "input_price": 0.05, "cached_input_price": 0.005, "output_price": 0.25,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model pricing",
        "pricing_selection_policy": "lowest published non-batch OpenAI processing tier (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6-luna",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6-luna",
        "cost_method": "Exact native OpenCode request counters; cache is included in input and reasoning in output. All requests below the long-context threshold.",
    },
    "gpt-6.1-sol-oc-medium": {
        "label": "GPT-6.1 Sol Medium (OpenCode)", "color": "#19856f", "marker": "^",
        "pricing_as_of": "2026-10-18", "pricing_model_id": "openai/gpt-6.1-sol",
        "input_price": 1.0, "cached_input_price": 0.05, "output_price": 5.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model pricing",
        "pricing_selection_policy": "lowest published non-batch OpenAI processing tier (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.1-sol",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.1-sol",
        "cost_method": "Exact native OpenCode request counters; cache is included in input and reasoning in output. All requests below the long-context threshold.",
    },
    "claude-sonnet-5.5-cc-medium": {
        "label": "Sonnet 5.5 Medium", "color": "#c97342", "marker": "s",
        "pricing_as_of": "2026-10-15", "pricing_model_id": "anthropic/claude-sonnet-5.5",
        "input_price": 2.0, "cached_input_price": 0.1, "output_price": 10.0,
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_selection_policy": "componentwise lowest live non-batch rates; no context tiers; historical profiles unchanged",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-sonnet-5.5/endpoints",
        "pricing_source_url": "https://platform.claude.com/docs/en/models/sonnet-5-5/overview",
        "cost_method": "Native cumulative token counts; cache creation at ordinary input rates.",
    },
    "claude-haiku-5.5-cc-medium": {
        "label": "Haiku 5.5 Medium", "color": "#dd9b45", "marker": "v",
        "pricing_as_of": "2026-10-14", "pricing_model_id": "anthropic/claude-haiku-5.5",
        "input_price": 0.1, "cached_input_price": 0.01, "output_price": 0.5,
        "context_threshold_tokens": 100_000,
        "long_input_price": 0.5, "long_cached_input_price": 0.05, "long_output_price": 2.5,
        "context_usage_path": "batches/20261012-111947/generation/context-usage/usage.jsonl",
        "context_source_commit": "71ba7cc523997c8fd1537d7a8159b583f260793d",
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_selection_policy": "lowest live non-batch rates in both request-context tiers; historical profiles unchanged",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-haiku-5.5/endpoints",
        "pricing_source_url": "https://platform.claude.com/docs/en/models/haiku-5-5/overview",
        "secondary_pricing_source_url": "https://platform.claude.com/docs/en/about-claude/pricing#long-context-pricing",
        "cost_method": "Request-context bands priced separately; cache creation at ordinary input rates. Mixed-tier output splits derived from native output and list-price totals.",
    },
    "gpt-6.1-sol-medium": {
        "label": "GPT-6.1 Sol Medium", "color": "#19856f", "marker": "o",
        "pricing_as_of": "2026-10-11", "pricing_model_id": "openai/gpt-6.1-sol",
        "input_price": 1.0, "cached_input_price": 0.05, "output_price": 5.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model pricing",
        "pricing_selection_policy": "lowest published non-batch OpenAI processing tier (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.1-sol",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.1-sol",
    },
    "gpt-6.1-sol-xhigh": {
        "label": "GPT-6.1 Sol XHigh", "color": "#19856f", "marker": "D",
        "pricing_as_of": "2026-10-11", "pricing_model_id": "openai/gpt-6.1-sol",
        "input_price": 1.0, "cached_input_price": 0.05, "output_price": 5.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model pricing",
        "pricing_selection_policy": "lowest published non-batch OpenAI processing tier (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6.1-sol",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6.1-sol",
    },
    "claude-opus-5.5-cc-medium": {
        "label": "Opus 5.5 Medium", "color": "#e35d32", "marker": "P",
        "pricing_as_of": "2026-10-06", "pricing_model_id": "anthropic/claude-opus-5.5",
        "input_price": 4.0, "cached_input_price": 0.2, "output_price": 20.0,
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-opus-5.5/endpoints",
        "pricing_source_url": "https://platform.claude.com/docs/en/about-claude/pricing",
    },
    "gpt-6-sol-medium": {
        "label": "GPT-6 Sol Medium", "color": "#216c47", "marker": "o",
        "pricing_as_of": "2026-10-02", "pricing_model_id": "openai/gpt-6-sol",
        "input_price": 1.0, "cached_input_price": 0.1, "output_price": 5.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model pricing",
        "pricing_selection_policy": "lowest published non-batch OpenAI processing tier (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6-sol",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6-sol",
    },
    "gpt-6-luna-medium": {
        "label": "GPT-6 Luna Medium", "color": "#73a942", "marker": "s",
        "pricing_as_of": "2026-10-02", "pricing_model_id": "openai/gpt-6-luna",
        "input_price": 0.05, "cached_input_price": 0.005, "output_price": 0.25,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model pricing",
        "pricing_selection_policy": "lowest published non-batch OpenAI processing tier (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6-luna",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6-luna",
    },
    "gpt-6-astra-medium": {
        "label": "GPT-6 Astra Medium", "color": "#123d6a", "marker": "D",
        "pricing_as_of": "2026-10-02", "pricing_model_id": "openai/gpt-6-astra",
        "input_price": 5.0, "cached_input_price": 0.5, "output_price": 25.0,
        "pricing_provider": "OpenAI", "pricing_provider_tag": "openai/flex", "pricing_quantization": "unknown",
        "pricing_source_kind": "official OpenAI model pricing",
        "pricing_selection_policy": "lowest published non-batch OpenAI processing tier (Flex); historical profiles unchanged",
        "pricing_catalog_url": "https://developers.openai.com/api/docs/pricing",
        "pricing_endpoint_url": "https://developers.openai.com/api/docs/models/gpt-6-astra",
        "pricing_source_url": "https://developers.openai.com/api/docs/models/gpt-6-astra",
    },
    "claude-fable-5-cc-medium": {
        "label": "Fable 5 Medium", "color": "#903820", "marker": "D",
        "pricing_as_of": "2026-09-29", "pricing_model_id": "anthropic/claude-fable-5",
        "input_price": 10.0, "cached_input_price": 1.0, "output_price": 50.0,
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-5-fable-20260609/endpoints",
        "pricing_source_url": "https://openrouter.ai/anthropic/claude-fable-5",
    },
    "claude-opus-5-cc-medium": {
        "label": "Opus 5 Medium", "color": "#bd5630", "marker": "^",
        "pricing_as_of": "2026-09-29", "pricing_model_id": "anthropic/claude-opus-5",
        "input_price": 5.0, "cached_input_price": 0.5, "output_price": 25.0,
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-opus-5/endpoints",
        "pricing_source_url": "https://openrouter.ai/anthropic/claude-opus-5",
    },
    "claude-sonnet-5-cc-medium": {
        "label": "Sonnet 5 Medium", "color": "#db9966", "marker": "s",
        "pricing_as_of": "2026-09-29", "pricing_model_id": "anthropic/claude-sonnet-5",
        "input_price": 2.0, "cached_input_price": 0.2, "output_price": 10.0,
        "pricing_provider": "Anthropic", "pricing_provider_tag": "anthropic", "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-sonnet-5/endpoints",
        "pricing_source_url": "https://openrouter.ai/anthropic/claude-sonnet-5",
    },
    "claude-haiku-4.5": {
        "label": "Haiku 4.5",
        "color": "#a8c8e8",
        "marker": "^",
        "pricing_model_id": "anthropic/claude-haiku-4.5",
        "input_price": 1.0,
        "cached_input_price": 0.1,
        "output_price": 5.0,
        "pricing_provider": "Anthropic",
        "pricing_provider_tag": "anthropic",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-4.5-haiku-20251001/endpoints",
        "pricing_source_url": "https://openrouter.ai/anthropic/claude-haiku-4.5",
    },
    "claude-opus-4.6": {
        "label": "Opus 4.6",
        "color": "#2060a0",
        "marker": "D",
        "pricing_model_id": "anthropic/claude-opus-4.6",
        "input_price": 5.0,
        "cached_input_price": 0.5,
        "output_price": 25.0,
        "pricing_provider": "Azure",
        "pricing_provider_tag": "azure/global",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-4.6-opus-20260205/endpoints",
        "pricing_source_url": "https://openrouter.ai/anthropic/claude-opus-4.6",
    },
    "claude-sonnet-4.5": {
        "label": "Sonnet 4.5",
        "color": "#5b9bd5",
        "marker": "s",
        "pricing_model_id": "anthropic/claude-sonnet-4.5",
        "input_price": 3.0,
        "cached_input_price": 0.3,
        "output_price": 15.0,
        "pricing_provider": "Google",
        "pricing_provider_tag": "google-vertex/global",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/anthropic/claude-4.5-sonnet-20250929/endpoints",
        "pricing_source_url": "https://openrouter.ai/anthropic/claude-sonnet-4.5",
    },
    "deepseek-v4-flash": {
        "label": "DeepSeek V4 Flash",
        "color": "#7b5ea7",
        "marker": "*",
        "pricing_model_id": "deepseek/deepseek-v4-flash",
        "input_price": 0.05866,
        "cached_input_price": 0.011732,
        "output_price": 0.11732,
        "pricing_provider": "StreamLake",
        "pricing_provider_tag": "streamlake/fp8",
        "pricing_quantization": "fp8",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/deepseek/deepseek-v4-flash-20260423/endpoints",
        "pricing_source_url": "https://openrouter.ai/deepseek/deepseek-v4-flash",
    },
    "gemini-3-pro-preview": {
        "label": "Gemini 3 Pro",
        "color": "#e8883a",
        "marker": "h",
        "pricing_model_id": "google/gemini-3-pro-preview",
        "input_price": 2.0,
        "cached_input_price": 0.2,
        "output_price": 12.0,
        "pricing_provider": "Google",
        "pricing_provider_tag": "retired",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "",
        "pricing_source_url": "https://openrouter.ai/google/gemini-3-pro-preview-20251117/providers",
        "secondary_pricing_source_url": "https://marginalhq.com/models/gemini-3-pro",
        "pricing_source_kind": "retired OpenRouter listing plus public cache-rate fallback",
        "pricing_selection_policy": "retired model fallback; no live endpoint available",
    },
    "gpt-4.1": {
        "label": "GPT-4.1",
        "color": "#8c6d5e",
        "marker": "X",
        "pricing_model_id": "openai/gpt-4.1",
        "input_price": 2.0,
        "cached_input_price": 0.5,
        "output_price": 8.0,
        "pricing_provider": "OpenAI",
        "pricing_provider_tag": "openai",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/openai/gpt-4.1-2025-04-14/endpoints",
        "pricing_source_url": "https://openrouter.ai/openai/gpt-4.1",
    },
    "gpt-5-mini": {
        "label": "GPT-5 Mini",
        "color": "#b8a089",
        "marker": "P",
        "pricing_model_id": "openai/gpt-5-mini",
        "input_price": 0.125,
        "cached_input_price": 0.0125,
        "output_price": 1.0,
        "pricing_provider": "OpenAI",
        "pricing_provider_tag": "openai/flex",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/openai/gpt-5-mini-2025-08-07/endpoints",
        "pricing_source_url": "https://openrouter.ai/openai/gpt-5-mini",
    },
    "gpt-5.2": {
        "label": "GPT-5.2",
        "color": "#2d8e2d",
        "marker": "o",
        "pricing_model_id": "openai/gpt-5.2",
        "input_price": 0.875,
        "cached_input_price": 0.0875,
        "output_price": 7.0,
        "pricing_provider": "OpenAI",
        "pricing_provider_tag": "openai/flex",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/openai/gpt-5.2-20251211/endpoints",
        "pricing_source_url": "https://openrouter.ai/openai/gpt-5.2",
    },
    "gpt-5.2-codex": {
        "label": "GPT-5.2 Codex",
        "color": "#6abf69",
        "marker": "v",
        "pricing_model_id": "openai/gpt-5.2-codex",
        "input_price": 1.75,
        "cached_input_price": 0.175,
        "output_price": 14.0,
        "pricing_provider": "Azure",
        "pricing_provider_tag": "azure",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/openai/gpt-5.2-codex-20260114/endpoints",
        "pricing_source_url": "https://openrouter.ai/openai/gpt-5.2-codex",
    },
    "gpt-5.6-luna-xhigh": {
        "label": "GPT-5.6 Luna XHigh",
        "color": "#2060a0",
        "marker": "D",
        "pricing_model_id": "openai/gpt-5.6-luna",
        "input_price": 0.1,
        "cached_input_price": 0.01,
        "output_price": 0.6,
        "pricing_provider": "OpenAI",
        "pricing_provider_tag": "openai/flex",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/openai/gpt-5.6-luna-20260709/endpoints",
        "pricing_source_url": "https://openrouter.ai/openai/gpt-5.6-luna",
    },
    "gpt-5.6-terra-xhigh": {
        "label": "GPT-5.6 Terra XHigh",
        "color": "#2d8e2d",
        "marker": "s",
        "pricing_model_id": "openai/gpt-5.6-terra",
        "input_price": 1.0,
        "cached_input_price": 0.1,
        "output_price": 6.0,
        "pricing_provider": "OpenAI",
        "pricing_provider_tag": "openai/flex",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/openai/gpt-5.6-terra-20260709/endpoints",
        "pricing_source_url": "https://openrouter.ai/openai/gpt-5.6-terra",
    },
    "gpt-5.6-sol-xhigh": {
        "label": "GPT-5.6 Sol XHigh",
        "color": "#e8883a",
        "marker": "^",
        "pricing_model_id": "openai/gpt-5.6-sol",
        "input_price": 1.0,
        "cached_input_price": 0.1,
        "output_price": 5.0,
        "pricing_provider": "OpenAI",
        "pricing_provider_tag": "openai/flex",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/openai/gpt-5.6-sol-20260709/endpoints",
        "pricing_source_url": "https://openrouter.ai/openai/gpt-5.6-sol",
    },
    "qwen-3.6-27B-udq4": {
        "label": "Qwen 3.6 27B U-DQ4",
        "color": "#c44e52",
        "marker": "<",
        "pricing_model_id": "qwen/qwen3.6-27b",
        "input_price": 0.3,
        "cached_input_price": 0.03,
        "output_price": 2.0,
        "pricing_provider": "Chutes",
        "pricing_provider_tag": "chutes/fp8",
        "pricing_quantization": "fp8",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/qwen/qwen3.6-27b-20260422/endpoints",
        "pricing_source_url": "https://openrouter.ai/qwen/qwen3.6-27b",
        "pricing_match_note": "underlying Qwen 3.6 27B FP8 API endpoint used as proxy for evaluated U-DQ4 quantization",
    },
    "qwen3.7-plus": {
        "label": "Qwen 3.7 Plus",
        "color": "#cc78bc",
        "marker": ">",
        "pricing_model_id": "qwen/qwen3.7-plus",
        "input_price": 0.32,
        "cached_input_price": 0.064,
        "output_price": 1.28,
        "pricing_provider": "Alibaba",
        "pricing_provider_tag": "alibaba",
        "pricing_quantization": "unknown",
        "pricing_endpoint_url": "https://openrouter.ai/api/v1/models/qwen/qwen3.7-plus-20260602/endpoints",
        "pricing_source_url": "https://openrouter.ai/qwen/qwen3.7-plus",
    },
}

GPT56_MODELS = {
    "gpt-5.6-luna-xhigh",
    "gpt-5.6-terra-xhigh",
    "gpt-5.6-sol-xhigh",
}
EXCLUDED_MODELS = {
    "qwen-3.6-27B-udq4-pi-t",
    "gpt-5.6-luna-low",
    "gpt-5.6-luna-medium",
    "gpt-5.6-terra-low",
    "gpt-5.6-terra-medium",
    "gpt-5.6-sol-low",
    "gpt-5.6-sol-medium",
}

# Offsets are in display points. These deliberately mirror the paper's manual
# annotation style and keep the dense central cluster readable.
LABEL_OFFSETS = {
    "deepseek-v4.1-flash-1214-oc-high": (-28, 23),
    "muse-ember-1.1-oc-medium": (-7, 41),
    "gpt-6.3-astra-medium": (20, 51),
    "gpt-6.2-astra-medium": (17, 36),
    "gpt-6.2-sol-medium": (0, 45),
    "claude-fable-5.1-cc-medium": (-7, -19),
    "gpt-6.1-terra-ultra": (9, 11),
    "beam-1.0-oc-medium": (8, -4),
    "gpt-6.1-terra-xhigh": (0, 25),
    "gpt-6.1-terra-medium": (8, -3),
    "claude-haiku-5.5-oc-medium": (0, -41),
    "deepseek-v4.1-flash-oc-high": (-9, -28),
    "gpt-6-luna-oc-medium": (8, 12),
    "gpt-6.1-sol-oc-medium": (-53, 57),
    "claude-sonnet-5.5-cc-medium": (8, 15),
    "claude-haiku-5.5-cc-medium": (-8, -10),
    "gpt-6.1-sol-medium": (0, 38),
    "gpt-6.1-sol-xhigh": (0, 35),
    "claude-opus-5.5-cc-medium": (-7, 12),
    "gpt-6-sol-medium": (-4, -28),
    "gpt-6-luna-medium": (7, -6),
    "gpt-6-astra-medium": (9, -4),
    "claude-fable-5-cc-medium": (-7, -8),
    "claude-opus-5-cc-medium": (-8, 13),
    "claude-sonnet-5-cc-medium": (7, -9),
    "deepseek-v4-flash": (-7, 2),
    "gpt-5-mini": (7, 0),
    "gpt-5.6-luna-xhigh": (0, -22),
    "qwen3.7-plus": (-7, 0),
    "claude-haiku-4.5": (-7, 0),
    "gpt-4.1": (7, 0),
    "qwen-3.6-27B-udq4": (-7, 2),
    "gpt-5.2-codex": (-7, -7),
    "gpt-5.2": (-7, -4),
    "gpt-5.6-terra-xhigh": (8, -16),
    "claude-sonnet-4.5": (7, 8),
    "gemini-3-pro-preview": (7, -7),
    "gpt-5.6-sol-xhigh": (8, -6),
    "claude-opus-4.6": (-7, 0),
}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, default=DEFAULT_INPUT)
    parser.add_argument("--figure", type=Path, default=DEFAULT_FIGURE)
    parser.add_argument("--table", type=Path, default=DEFAULT_TABLE)
    parser.add_argument("--font", type=Path, help="Register an explicit TTF/OTF without installing it")
    return parser.parse_args()


def load_and_validate(path: Path) -> pd.DataFrame:
    frame = pd.read_csv(path)
    required = {
        "model",
        "overall_score",
        "input_tokens",
        "output_tokens",
        "cached_tokens",
        "total_tokens",
    }
    missing = required - set(frame.columns)
    if missing:
        raise ValueError(f"missing required columns: {', '.join(sorted(missing))}")

    observed_models = set(frame["model"])
    expected_models = set(MODELS) | EXCLUDED_MODELS
    if observed_models != expected_models:
        missing_models = sorted(expected_models - observed_models)
        extra_models = sorted(observed_models - expected_models)
        raise ValueError(
            "unexpected source model set: "
            f"missing={missing_models or 'none'}, extra={extra_models or 'none'}"
        )

    selected = frame[frame["model"].isin(MODELS)].copy()
    selected["overall_score"] = pd.to_numeric(
        selected["overall_score"], errors="raise"
    )
    selected["total_tokens"] = pd.to_numeric(
        selected["total_tokens"], errors="coerce"
    )
    if selected[["model", "overall_score"]].isna().any().any():
        raise ValueError("selected model and score values must be complete")
    if not selected["overall_score"].between(0, 10).all():
        raise ValueError("overall_score must be within the inclusive range 0-10")

    counts = selected.groupby("model", sort=False).size()
    if counts.nunique() != 1:
        detail = ", ".join(f"{model}={count}" for model, count in counts.items())
        raise ValueError(f"models do not have a balanced score count: {detail}")

    split_columns = ["input_tokens", "output_tokens", "cached_tokens"]
    numeric_splits = selected[split_columns].apply(pd.to_numeric, errors="coerce")
    complete_splits = numeric_splits.notna().all(axis=1)
    if not complete_splits.groupby(selected["model"]).any().all():
        raise ValueError("each model needs at least one complete token split")
    complete = numeric_splits[complete_splits]
    if not np.isfinite(complete).all().all() or (complete < 0).any().any():
        raise ValueError("token counts must be finite and non-negative")
    if (complete["cached_tokens"] > complete["input_tokens"]).any():
        raise ValueError("cached_tokens must be a subset of input_tokens")

    selected[split_columns] = numeric_splits
    exact = selected[selected["model"].isin(GPT56_MODELS) | selected["model"].str.startswith(("gpt-6-", "gpt-6."))]
    if exact[split_columns].isna().any().any():
        raise ValueError("GPT-5.6 and GPT-6 profiles require complete native token breakdowns")
    if not (exact["total_tokens"] == exact["input_tokens"] + exact["output_tokens"]).all():
        raise ValueError("Inclusive native token totals disagree")
    if exact["total_tokens"].isna().any() or not (exact["total_tokens"] > 0).all():
        raise ValueError("Native total-token values must be complete and positive")
    return selected


def aggregate(frame: pd.DataFrame, context_usage: dict | None = None) -> pd.DataFrame:
    rows = []
    for model, group in frame.groupby("model", sort=False):
        config = MODELS[model]
        score_run_count = len(group)
        mean_score = group["overall_score"].mean()

        uncertain_usage_run_count = 0
        if config.get("recorded_native_tree_usage"):
            uncertain_usage_run_count = sum(verify_recorded_tree_row(row) for _, row in group.iterrows())
        elif "token_usage_complete" in group:
            partial = group["token_usage_complete"].astype(str).str.lower().eq("false")
            if group.loc[partial, ["input_tokens", "output_tokens", "cached_tokens", "total_tokens"]].notna().any().any():
                raise ValueError("Incomplete usage must not supply full-task token or cost fields")

        cost_rows = group.dropna(
            subset=["input_tokens", "output_tokens", "cached_tokens"]
        ).copy()
        for column in ["input_tokens", "output_tokens", "cached_tokens"]:
            cost_rows[column] = pd.to_numeric(cost_rows[column], errors="raise")
        cost_run_count = len(cost_rows)
        per_run_cost = (
            (cost_rows["input_tokens"] - cost_rows["cached_tokens"])
            * config["input_price"]
            + cost_rows["cached_tokens"] * config["cached_input_price"]
            + cost_rows["output_tokens"] * config["output_price"]
        ) / 1_000_000
        if "context_threshold_tokens" in config:
            usage = context_usage if context_usage is not None else load_context_usage(
                REPOSITORY_ROOT / config["context_usage_path"])
            costs = []
            for _, cost_row in cost_rows.iterrows():
                run_id = f"{cost_row['benchmark']}_{model}_{cost_row['par_type']}_r{int(cost_row['run'])}"
                if run_id not in usage:
                    raise ValueError(f"missing request-context evidence: {run_id}")
                costs.append(context_run_cost(cost_row, config, usage[run_id]))
            per_run_cost = pd.Series(costs, dtype=float)
        estimated_cost = per_run_cost.mean()
        mean_total_tokens = (
            cost_rows["input_tokens"] + cost_rows["output_tokens"]
        ).mean()
        mean_input_tokens = cost_rows["input_tokens"].mean()
        mean_cached_tokens = cost_rows["cached_tokens"].mean()
        mean_output_tokens = cost_rows["output_tokens"].mean()
        effective_price = np.nan
        cost_method = (
            "uncached input, cached input, and output tokens priced separately"
        )
        cost_method = config.get("cost_method", cost_method)

        rows.append(
            {
                "model": model,
                "model_label": config["label"],
                "score_run_count": score_run_count,
                "cost_run_count": cost_run_count,
                "uncertain_usage_run_count": uncertain_usage_run_count,
                "mean_overall_score": mean_score,
                "mean_total_tokens": mean_total_tokens,
                "mean_input_tokens": mean_input_tokens,
                "mean_cached_input_tokens": mean_cached_tokens,
                "mean_output_tokens": mean_output_tokens,
                "input_price_usd_per_million": config["input_price"],
                "cached_input_price_usd_per_million": config[
                    "cached_input_price"
                ],
                "output_price_usd_per_million": config["output_price"],
                "request_input_threshold_tokens": config.get("context_threshold_tokens", np.nan),
                "long_input_price_usd_per_million": config.get("long_input_price", np.nan),
                "long_cached_input_price_usd_per_million": config.get("long_cached_input_price", np.nan),
                "long_output_price_usd_per_million": config.get("long_output_price", np.nan),
                "context_usage_path": config.get("context_usage_path", ""),
                "context_source_commit": config.get("context_source_commit", ""),
                "effective_price_usd_per_million": effective_price,
                "estimated_cost_usd_per_run": estimated_cost,
                "pricing_as_of": config.get("pricing_as_of", PRICING_AS_OF),
                "pricing_model_id": config["pricing_model_id"],
                "pricing_provider": config["pricing_provider"],
                "pricing_provider_tag": config["pricing_provider_tag"],
                "pricing_quantization": config["pricing_quantization"],
                "pricing_source_kind": config.get(
                    "pricing_source_kind",
                    "OpenRouter cheapest available endpoint",
                ),
                "pricing_selection_policy": config.get(
                    "pricing_selection_policy", PRICING_SELECTION_POLICY
                ),
                "pricing_catalog_url": config.get("pricing_catalog_url", OPENROUTER_CATALOG_URL),
                "pricing_endpoint_url": config["pricing_endpoint_url"],
                "pricing_source_url": config["pricing_source_url"],
                "secondary_pricing_source_url": config.get(
                    "secondary_pricing_source_url", ""
                ),
                "pricing_match_note": config.get("pricing_match_note", "exact model"),
                "cost_method": cost_method,
            }
        )
    return (
        pd.DataFrame(rows)
        .sort_values("estimated_cost_usd_per_run", kind="stable")
        .reset_index(drop=True)
    )


def write_table(summary: pd.DataFrame, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    summary.to_csv(path, index=False, float_format="%.6f", lineterminator="\n")


def configure_plot_style() -> None:
    required_font = "Roboto Condensed"
    available = {font.name for font in font_manager.fontManager.ttflist}
    if required_font not in available:
        for font_path in font_manager.findSystemFonts():
            compact_name = Path(font_path).stem.lower().replace("-", "").replace("_", "")
            if "robotocondensed" not in compact_name:
                continue
            font_manager.fontManager.addfont(font_path)
        available = {font.name for font in font_manager.fontManager.ttflist}
    if required_font not in available:
        raise RuntimeError(
            "Roboto Condensed is required to reproduce the paper figure styling"
        )
    plt.rcParams.update(
        {
            "font.family": "sans-serif",
            "font.sans-serif": [required_font],
            "font.size": 10,
            "axes.labelsize": 11,
            "xtick.labelsize": 9,
            "ytick.labelsize": 9,
            "pdf.fonttype": 42,
        }
    )


def _format_cost(value: float, _position: float) -> str:
    if value < 0.01:
        return f"${value:.3f}"
    if value < 0.1:
        return f"${value:.2f}"
    if value < 1:
        return f"${value:.1f}"
    return f"${value:.0f}"


def draw_figure(summary: pd.DataFrame, path: Path) -> None:
    configure_plot_style()
    figure, axis = plt.subplots(figsize=(9.5, 6.25))

    for row in summary.itertuples(index=False):
        config = MODELS[row.model]
        axis.scatter(
            row.estimated_cost_usd_per_run,
            row.mean_overall_score,
            s=76,
            color=config["color"],
            marker=config["marker"],
            edgecolor="black",
            linewidth=0.8,
            zorder=3,
        )
        offset_x, offset_y = LABEL_OFFSETS[row.model]
        centered = offset_x == 0 or row.model == "deepseek-v4.1-flash-1214-oc-high"
        right = offset_x < 0 and not centered
        axis.annotate(
            row.model_label + (" *" if row.uncertain_usage_run_count else ""),
            (row.estimated_cost_usd_per_run, row.mean_overall_score),
            xytext=(offset_x, offset_y),
            textcoords="offset points",
            ha="center" if centered else ("right" if right else "left"),
            va="center",
            fontsize=8.5,
            arrowprops={
                "arrowstyle": "-", "color": config["color"], "linewidth": 0.5, "shrinkB": 6,
                "relpos": (0.5 if centered else float(right), 0.5),
            }
            if abs(offset_y) >= 15 else None,
            zorder=4,
        )

    axis.set_xscale("log")
    axis.set_xlim(min(0.012, summary.estimated_cost_usd_per_run.min() * 0.75), max(1.55, summary.estimated_cost_usd_per_run.max() * 1.8))
    axis.set_ylim(3.1, max(9.65, summary.mean_overall_score.max() + 0.5))
    axis.xaxis.set_major_locator(FixedLocator([0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0]))
    axis.xaxis.set_major_formatter(FuncFormatter(_format_cost))
    axis.set_yticks(np.arange(3.5, 9.1, 0.5))
    axis.set_xlabel("Estimated API Cost per Run (USD, log scale)")
    axis.set_ylabel("Mean Overall Score")
    axis.grid(alpha=0.3, which="major")
    axis.grid(alpha=0.12, which="minor", axis="x")
    has_lower_bounds = (summary.uncertain_usage_run_count > 0).any()
    figure.tight_layout(rect=(0, 0.04 if has_lower_bounds else 0, 1, 1))
    if has_lower_bounds:
        figure.text(0.5, 0.01, "* Recorded-usage cost lower bound; interrupted child requests may add usage.",
                    ha="center", fontsize=7)

    path.parent.mkdir(parents=True, exist_ok=True)
    figure.savefig(
        path,
        format="pdf",
        metadata={
            "Title": "Mean score versus estimated API cost for all evaluated models",
            "Author": "Peter Thoman and Philipp Gschwandtner",
            "Subject": "Expanded local evaluation results",
            "Keywords": "LLM evaluation, score, API cost, OpenRouter",
            "Creator": "analysis/src/all_models_score_vs_cost.py",
            "Producer": f"Matplotlib {matplotlib.__version__}",
            "CreationDate": FIXED_PDF_TIMESTAMP,
            "ModDate": FIXED_PDF_TIMESTAMP,
        },
    )
    plt.close(figure)


def main() -> None:
    args = parse_args()
    if args.font:
        font_manager.fontManager.addfont(args.font)
    frame = load_and_validate(args.input)
    summary = aggregate(frame)
    write_table(summary, args.table)
    draw_figure(summary, args.figure)
    print(
        f"Wrote {args.figure} and {args.table} from {len(frame):,} rows "
        f"across {len(summary)} models."
    )


if __name__ == "__main__":
    main()
