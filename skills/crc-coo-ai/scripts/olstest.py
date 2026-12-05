#!/usr/bin/env python3
"""olstest.py — drive OpenShift Lightspeed /v1/streaming_query and grade tool use.

Usage:
  olstest.py --query "<prompt>" [--expect a,b|c,d] [--answer-regex RE] [--runs N] [--max-tools K]
             [--provider P --model M] [--deny] [--show-answer]
Env: OLS_URL (default https://localhost:19450), OLS_TOKEN (required),
     OLS_INSECURE=1 (skip TLS verify for a localhost port-forward).

- approval_required events are answered via POST /v1/tool-approvals/decision
  (approved=true unless --deny), as the same user, so approvalType
  always|tool_annotations does not block automated runs.
- --expect: ordered subsequence of tool names that must appear in each run;
  'b|c' accepts either tool at that position (e.g. both korrel8r graph tools).
- --require-success 'a|b': at least one call of these tools returned a
  non-error result (failed calls are listed with '!').
- --answer-regex: case-insensitive regex the final answer must match
  (e.g. the known root cause of a simulated incident).
- --max-tools: a run fails if it made more tool calls than K (quality bar).
Output: one 'RUN i: PASS|FAIL tools=[...] approvals=n secs=s' line per run,
then 'RESULT pass=x/N' (exit 0 when every run passed, else 1).
"""
import argparse, json, os, re, ssl, sys, time, urllib.error, urllib.request

ap = argparse.ArgumentParser()
ap.add_argument("--query", required=True)
ap.add_argument("--expect", default="")
ap.add_argument("--answer-regex", default="")
ap.add_argument("--require-success", default="")
ap.add_argument("--runs", type=int, default=1)
ap.add_argument("--max-tools", type=int, default=0)
ap.add_argument("--provider")
ap.add_argument("--model")
ap.add_argument("--deny", action="store_true")
ap.add_argument("--show-answer", action="store_true")
ap.add_argument("--timeout", type=int, default=600)
a = ap.parse_args()

base = os.environ.get("OLS_URL", "https://localhost:19450").rstrip("/")
ctx = ssl._create_unverified_context() if os.environ.get("OLS_INSECURE") == "1" \
    else ssl.create_default_context()
hdr = {"Authorization": "Bearer " + os.environ["OLS_TOKEN"], "Content-Type": "application/json"}


def post(path, body, timeout=60):
    req = urllib.request.Request(base + path, data=json.dumps(body).encode(), headers=hdr, method="POST")
    return urllib.request.urlopen(req, context=ctx, timeout=timeout)


def is_subseq(expect, seen):
    it = iter(seen)
    return all(any(s in e.split("|") for s in it) for e in expect)


def run_once(i):
    body = {"query": a.query, "media_type": "application/json"}
    if a.provider: body["provider"] = a.provider
    if a.model: body["model"] = a.model
    tools, approvals, answer, errors, results = [], 0, [], [], []
    t0 = time.time()
    try:
        r = post("/v1/streaming_query", body, timeout=a.timeout)
        for raw in r:
            line = raw.decode(errors="replace").strip()
            if not line.startswith("data:"):
                continue
            try:
                ev = json.loads(line[5:])
            except json.JSONDecodeError:
                continue
            kind, data = ev.get("event"), ev.get("data") or {}
            if kind == "token":
                answer.append(str(data.get("token", "")))
            elif kind == "tool_call":
                tools.append(data.get("name") or data.get("tool_name") or "?")
            elif kind == "approval_required":
                approvals += 1
                post("/v1/tool-approvals/decision",
                     {"approval_id": data["approval_id"], "approved": not a.deny}).read()
            elif kind == "tool_result":
                st = str(data.get("status", ""))
                ok_result = not st or st.lower() in ("success", "ok")
                results.append((data.get("name") or data.get("tool_name") or "?", ok_result))
                if not ok_result:
                    errors.append("%s: %s" % (data.get("name") or data.get("tool_name") or "?",
                                              str(data.get("content", ""))[:200]))
            elif kind == "error":
                errors.append(json.dumps(data)[:300])
    except urllib.error.HTTPError as e:
        errors.append("HTTP %s: %s" % (e.code, e.read()[:300]))
    except Exception as e:  # noqa: BLE001 — report any transport failure
        errors.append(repr(e)[:300])
    secs = time.time() - t0
    expect = [x for x in a.expect.split(",") if x]
    ok = not [e for e in errors if e.startswith(("HTTP", "{"))] and is_subseq(expect, tools)
    text = "".join(answer)
    if a.require_success:
        want = a.require_success.split("|")
        if not any(n in want and good for n, good in results):
            ok = False
            errors.append("no successful call of " + a.require_success)
    if a.answer_regex and not re.search(a.answer_regex, text, re.I | re.S):
        ok = False
        errors.append("answer does not match --answer-regex")
    if a.max_tools and len(tools) > a.max_tools:
        ok = False
    print("RUN %d: %s tools=%s approvals=%d secs=%.0f" % (i, "PASS" if ok else "FAIL", tools, approvals, secs))
    for e in errors:
        print("   ! " + e)
    if a.show_answer:
        print("   answer: " + "".join(answer)[:1500].replace("\n", "\n           "))
    return ok


passed = sum(run_once(i + 1) for i in range(a.runs))
print("RESULT pass=%d/%d" % (passed, a.runs))
sys.exit(0 if passed == a.runs else 1)
