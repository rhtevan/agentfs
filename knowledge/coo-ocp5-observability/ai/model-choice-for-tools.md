---
type: Decision
title: Model Choice for OLS Observability Tool Calls
description: Model choice for OLS observability tool calls on CRC — the original Qwen-first decision, the measured Qwen/glm/Opus results (tool-result inspection, answer quality, Responses API), and the revised decision to make claude-opus-5-5 the OLS default.
tags: [openshift-lightspeed, llm, qwen, tool-calling, context-window, decision]
timestamp: 2026-12-04T23:25:00-05:00
---

# Model Choice for OLS Observability Tool Calls

## Decision

Test with the existing default model (`corp-models` /
`Qwen3.8-27B-FP8`, a remote OpenAI-compatible endpoint) first. Switch to
a frontier provider only as a one-off diagnostic comparison, and only
with the user's consent at that time. Never change the default model
from an observability skill; crc-ols owns providers and models.

## Why the earlier "use a frontier model" advice was too broad

- The lightspeed-console warning concerns *small* models ("gpt-5.4-mini
  was inconsistent").
- The crc-ols advice "keep a cloud provider as the default" came from
  **3B llama.cpp** models that overflowed a 16K context with about
  11.7K tokens of tool definitions (HTTP 413).
- A 27B FP8 model on a vLLM-class endpoint is a different class of model.

## Pass thresholds

| Test | Pass |
|------|------|
| Dashboard prompt | `show_timeseries` called in ≥ 4 of 5 runs; chart renders; PersesDashboard saved |
| Incident chain | `get_incidents` → `create_neighbors_graph` → `show_timeseries` completes within `maxIterations: 5` |

## Risks

1. Tool definitions grow from about 34 to about 43 tools. If the endpoint
   serves a small context, expect 413 errors or truncation. The
   `ToolFiltering` gate (topK 10) is the mitigation.
2. How the endpoint parses tool calls and handles thinking mode is
   outside our control.
3. `maxIterations: 5` may be too low for multi-step chains with retries.

## Revision (2026-12-04, measured)

**Decision now:** the OLS default is `google-anthropic/claude-opus-5-5`.
The user chose it after the measurements below; crc-ols
`switch-provider.sh` made the change. Qwen is still tested explicitly, so
that every integration works with any model.

| Finding | Qwen3.8-27B-FP8 | glm-5-3 | claude-opus-5-5 |
|---------|-----------------|---------|-----------------|
| Tool-result inspection on raw `get_incidents` (has `<INSTRUCTIONS>`) | blocked 3/3 (OLS), 5/5 (replay) | blocked 1/5 (replay) | passed 3/3 |
| Same, after the crc-coo-ai filter strips the block | passed 3/3 | not testable in OLS | passed 3/3 |
| Usable from OLS on the corp broker | yes | **no**: `/v1/responses` → 404 `unsupported_path` | yes (Vertex) |
| Incident summary quality | slips: took kube-state-metrics scrape labels (`container`, `job`) for the failing workload; "MTL" | n/a | correct; noted that the firing incidents were silenced |
| Latency per `get_incidents` answer | 22–51 s | n/a | 9–10 s |

Lessons:
- In OLS 2.0 the chat model is also the **safety classifier** for tool
  output, so a model change also changes which tool results get through.
- Make tool output model-independent (strip prompt text) rather than
  relying on the model's judgement.
- The original threshold "complete within `maxIterations: 5`" is a
  quality bar. The configured value is 20 (crc-ols tuning for Vertex).

## Revised pass thresholds (measured)

| Test | Original | Revised | Measured |
|------|----------|---------|----------|
| Chart prompt | `show_timeseries` in ≥ 4/5 | unchanged | Opus 5/5; Qwen 1/1 smoke |
| Incident chain | `get_incidents` → `create_neighbors_graph` → `show_timeseries` within 5 tool calls | `get_incidents` → a **successful** korrel8r graph tool (`create_neighbors_graph` **or** `create_goals_graph`) → `show_timeseries`, and the answer names the root cause; tool count and time reported, not graded | Opus 3/3 (10–14 calls, 38–41 s, root cause right every time); Qwen smoke: root cause right, korrel8r call failed, 134 s |

Why it was revised: with 48 tools available, both models investigate
broadly (pods, logs, events, services, graph, metric, chart), and Opus
consistently chooses `create_goals_graph`. A tool-count cap measured how
thorough the model was, not whether its answer was right.

Test policy after the default changed (user decision): full tests on the
default (Opus); a single smoke run on Qwen that checks for blocking (inspection
or errors) without grading quality.
