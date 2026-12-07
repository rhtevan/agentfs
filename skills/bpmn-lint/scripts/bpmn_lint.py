#!/usr/bin/env python3
"""bpmn_lint.py — explicit-gateway flow rules for BPMN 2.0 XML and draw.io BPMN diagrams.

Rule IDs (T1, T2, E1, E2, E3) and their meaning are defined in the owning
SKILL.md. This file only implements them.
Exit codes: 0 conform, 1 violations, 2 usage / parse error.
"""
import re
import sys
import xml.etree.ElementTree as ET

BPMN_NS = "http://www.omg.org/spec/BPMN/20100524/MODEL"
NS = {"b": BPMN_NS}
ACTIVITIES = ("task", "userTask", "serviceTask", "scriptTask", "sendTask",
              "receiveTask", "manualTask", "businessRuleTask", "subProcess",
              "callActivity", "transaction")
EVENTS = ("startEvent", "intermediateThrowEvent", "intermediateCatchEvent",
          "endEvent", "boundaryEvent")
DRAWIO_FLOW = ("mxgraph.bpmn.task2", "mxgraph.bpmn.event", "mxgraph.bpmn.gateway2")


class Node:
    __slots__ = ("nid", "kind", "role", "name", "skip_t1", "inc", "out")

    def __init__(self, nid, kind, role, name, skip_t1=False):
        # kind: task | event | gateway ; role: start | end | boundary | mid
        self.nid, self.kind, self.role, self.name = nid, kind, role, name
        self.skip_t1 = skip_t1
        self.inc, self.out = [], []  # lists of (flow_id, label_or_condition)


def plain(text):
    text = re.sub(r"<br\s*/?>", " ", text or "")
    return re.sub(r"<[^>]+>", "", text).strip()


def load_bpmn(root):
    nodes = {}
    for tag in ACTIVITIES:
        for el in root.iter(f"{{{BPMN_NS}}}{tag}"):
            # event sub-processes have no sequence flows by definition
            skip = el.get("triggeredByEvent") == "true"
            n = Node(el.get("id"), "task", "mid", el.get("name") or el.get("id"), skip)
            if el.get("default"):
                n.out.append(("default-attr", f"default={el.get('default')}"))
            nodes[n.nid] = n
    for tag in EVENTS:
        role = {"startEvent": "start", "endEvent": "end", "boundaryEvent": "boundary"}.get(tag, "mid")
        for el in root.iter(f"{{{BPMN_NS}}}{tag}"):
            nodes[el.get("id")] = Node(el.get("id"), "event", role, el.get("name") or el.get("id"))
    for el in root.iter():
        if el.tag.startswith(f"{{{BPMN_NS}}}") and el.tag.endswith("Gateway"):
            nodes[el.get("id")] = Node(el.get("id"), "gateway", "mid", el.get("name") or el.get("id"))
    for f in root.iter(f"{{{BPMN_NS}}}sequenceFlow"):
        s, t = f.get("sourceRef"), f.get("targetRef")
        cond = f.find("b:conditionExpression", NS)
        mark = "conditionExpression" if cond is not None else ""
        if s in nodes:
            nodes[s].out.append((f.get("id"), mark))
        if t in nodes:
            nodes[t].inc.append((f.get("id"), mark))
    # "default-attr" is a pseudo-flow used only to report T2; drop it from counts
    return nodes


def load_drawio(root):
    cells = {c.get("id"): c for c in root.iter("mxCell")}

    def shape(c):
        m = re.search(r"shape=([\w.]+)", c.get("style") or "")
        return m.group(1) if m else ""

    def outline(c):
        m = re.search(r"outline=(\w+)", c.get("style") or "")
        return m.group(1) if m else ""

    flow = {i: c for i, c in cells.items() if c.get("vertex") == "1" and shape(c) in DRAWIO_FLOW}
    containers = {c.get("parent") for c in flow.values()}
    child_label = {c.get("parent"): plain(c.get("value")) for c in cells.values()
                   if c.get("vertex") == "1" and "edgeLabel" in (c.get("style") or "")
                   and plain(c.get("value"))}
    nodes = {}
    for i, c in flow.items():
        sh, ol = shape(c), outline(c)
        if sh == "mxgraph.bpmn.task2":
            nodes[i] = Node(i, "task", "mid", plain(c.get("value")) or i)
            nodes[i].skip_t1 = i in containers  # provisional; confirmed below
        elif sh == "mxgraph.bpmn.event":
            role = {"standard": "start", "end": "end", "boundInt": "boundary",
                    "boundNonint": "boundary"}.get(ol, "mid")
            nodes[i] = Node(i, "event", role, plain(c.get("value")) or i)
        else:
            nodes[i] = Node(i, "gateway", "mid", plain(c.get("value")) or i)
    for c in cells.values():
        if c.get("edge") != "1" or "endArrow=block" not in (c.get("style") or ""):
            continue  # not a sequence flow (data association, annotation, ...)
        s, t = c.get("source"), c.get("target")
        if s in nodes and t in nodes:
            label = plain(c.get("value")) or child_label.get(c.get("id"), "")
            nodes[s].out.append((c.get("id"), label))
            nodes[t].inc.append((c.get("id"), label))
    for n in nodes.values():
        # a task-shaped container is an event sub-process only if it has no flows
        if n.skip_t1 and (n.inc or n.out):
            n.skip_t1 = False
    return nodes


def check(nodes):
    errors = []
    for n in nodes.values():
        out_flows = [o for o in n.out if o[0] != "default-attr"]
        n_in, n_out = len(n.inc), len(out_flows)
        if n.kind == "task" and not n.skip_t1:
            if n_in != 1 or n_out != 1:
                errors.append(f"T1 task '{n.name}' in={n_in} out={n_out}")
            for fid, mark in n.out:
                if mark:
                    errors.append(f"T2 task '{n.name}' outgoing {fid}: {mark}")
        elif n.kind == "event":
            if n_in > 1 and n.role != "end":
                errors.append(f"E1 event '{n.name}' has {n_in} incoming flows")
            if n_out > 1:
                errors.append(f"E2 event '{n.name}' has {n_out} outgoing flows")
            if n.role in ("start", "boundary") and n_in:
                errors.append(f"E3 {n.role} event '{n.name}' has {n_in} incoming flows")
    return errors


def lint(path):
    root = ET.parse(path).getroot()
    if root.tag == f"{{{BPMN_NS}}}definitions":
        fmt, nodes = "bpmn", load_bpmn(root)
    elif root.tag == "mxfile" or root.find(".//mxCell") is not None:
        fmt, nodes = "drawio", load_drawio(root)
    else:
        raise ValueError("not a BPMN 2.0 XML or draw.io file")
    kinds = {k: sum(1 for n in nodes.values() if n.kind == k) for k in ("task", "event", "gateway")}
    flows = sum(len([o for o in n.out if o[0] != "default-attr"]) for n in nodes.values())
    summary = (f"{path} [{fmt}]: tasks={kinds['task']} events={kinds['event']} "
               f"gateways={kinds['gateway']} flows={flows}")
    return summary, check(nodes)


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print("usage: bpmn_lint.py FILE [FILE ...]   (.bpmn XML or .drawio)")
        return 2
    failed = False
    for path in argv[1:]:
        try:
            summary, errors = lint(path)
        except (ET.ParseError, OSError, ValueError) as exc:
            print(f"❌ ERROR {path}: {exc}")
            return 2
        print(("✅ PASS " if not errors else "❌ FAIL ") + summary)
        for err in errors:
            print(f"   {err}")
        failed = failed or bool(errors)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
