#!/usr/bin/env python3
"""mac-steps.py — 워크플로 파일에서 맥 작업의 단계를 적힌 그대로 뽑는다.

왜: 래퍼 저장소의 맥 검사를 이 맥에서 돌릴 때 명령 목록을 손으로 베끼면, 워크플로가 바뀐 날부터 어긋난다.
그래서 GitHub 이 읽을 바로 그 파일에서 읽는다. 모르는 모양이 하나라도 있으면 아무것도 뽑지 않고 멈춘다 —
잘못 뽑은 검사가 통과하는 것보다 GitHub 을 기다리는 것이 낫다.

쓰는 법: python3 tools/mac-steps.py <워크플로 파일 | ->
  0  표준 출력에 JSON [{"job": 검사 이름, "depth": 받을 커밋 깊이(0 = 모두), "shell": "" | "bash", "steps": [{"name": …, "run": …}]}]
  3  모르는 모양이거나 맥 작업이 없다 (까닭은 표준 오류에 한 줄) — 이 맥에서 돌리지 않는다

아는 모양: matrix 는 한 줄 목록([a, b])만 · 맥 작업의 단계는 checkout 하나와 name · if · run 뿐 · if 는 runner.os 만 ·
식(${{ … }})은 matrix 만 · 작업의 defaults 는 shell: bash 만. env · 다른 액션 · 설치 명령(brew 밖)이 있으면 멈춘다.
YAML 도구가 없는 맥에서도 돈다.
"""
import json
import re
import sys

KEY = re.compile(r"^([A-Za-z_][\w-]*):(?:\s+(.*))?$")
MATRIX = re.compile(r"\$\{\{\s*matrix\.([\w-]+)\s*\}\}")
INSTALL = re.compile(r"\b(?:apt|apt-get|port|pip3?|pipx|gem|cargo|go|npm|yarn|pnpm|bun)\s+(?:-\S+\s+)*(?:install|i|add)\b")
TOP_KEYS = {"name", "run-name", "on", "permissions", "concurrency", "jobs"}
JOB_KEYS = {"name", "needs", "if", "runs-on", "timeout-minutes", "permissions", "strategy", "defaults", "steps"}


class Unknown(Exception):
    """모르는 모양 — 이 맥에서 돌리지 않는다."""


# @pure block
# 역할: 들여 쓴 줄 묶음을 떼어 앞 칸을 지운다
# 종류: 꺼내기/release
# 예: ["  a: 1", "b: 2"], 0 → [["a: 1"], 1]
def block(lines, i):
    body = []
    while i < len(lines) and (not lines[i].strip() or lines[i].startswith(" ")):
        body.append(lines[i])
        i += 1
    while body and not body[-1].strip():
        body.pop()
    first = next((line for line in body if line.strip()), "")
    cut = len(first) - len(first.lstrip(" "))
    if any(line.strip() and len(line) - len(line.lstrip(" ")) < cut for line in body):
        raise Unknown("들여쓰기가 섞인 묶음: " + first.strip())
    return [line[cut:] if line.strip() else "" for line in body], i


# @pure mapping
# 역할: '열쇠: 값' 줄들을 열쇠마다 (값, 들여 쓴 묶음)으로 나눈다
# 종류: 꺼내기/release
# 예: ["a: 1", "b:", "  c: 2"] → {"a": ["1", []], "b": ["", ["c: 2"]]}
def mapping(lines):
    out, i = {}, 0
    while i < len(lines):
        line = lines[i]
        if not line.strip() or line.startswith("#"):
            i += 1
            continue
        found = KEY.match(line)
        if not found or found.group(1) in out:
            raise Unknown("읽지 못한 줄: " + line.strip())
        body, i = block(lines, i + 1)
        out[found.group(1)] = ((found.group(2) or "").strip(), body)
    return out


# @pure sequence
# 역할: '- ' 로 시작하는 줄들을 항목마다의 줄로 나눈다
# 종류: 꺼내기/release
# 예: ["- a: 1", "  b: 2", "- a: 3"] → [["a: 1", "b: 2"], ["a: 3"]]
def sequence(lines):
    items = []
    for line in lines:
        if line.startswith("- "):
            items.append([line[2:]])
        elif items and (not line.strip() or line.startswith("  ")):
            items[-1].append(line[2:])
        elif line.strip() and not line.startswith("#"):
            raise Unknown("목록이 아닌 줄: " + line.strip())
    return items


# @pure scalar
# 역할: 한 줄 값에서 따옴표와 뒤 설명을 걷어낸다
# 종류: 다듬기/release
# 예: "'macos-latest'  # 맥" → "macos-latest"
def scalar(value):
    quoted = re.match(r"""^(["'])([^"'\\]*)\1\s*(?:#.*)?$""", value)
    if quoted:
        return quoted.group(2)
    if value[:1] and value[0] in "\"'&*!|>{[%@`":
        raise Unknown("읽지 못한 값: " + value)
    return re.sub(r"\s+#.*$", "", value)


# @pure text
# 역할: 한 줄 값이나 여러 줄 묶음(| · >)을 글로 편다
# 종류: 변환/release
# 예: "|", ["a", "b"] → "a\nb\n"
def text(value, body):
    if value in ("|", "|-", "|+"):
        return "\n".join(body) + "\n"
    if value in (">", ">-", ">+") and all(line.strip() and not line.startswith(" ") for line in body):
        return " ".join(body)
    if body:
        raise Unknown("여러 줄에 걸친 값: " + (value or body[0]))
    return scalar(value)


# @pure fill
# 역할: 글 속의 matrix 식을 값으로 바꾼다
# 종류: 변환/release
# 예: "맥 ${{ matrix.part }}/3", {"part": "2"} → "맥 2/3"
def fill(words, combo):
    out = MATRIX.sub(lambda m: combo[m.group(1)] if m.group(1) in combo else m.group(0), words)
    if "${{" in out:
        raise Unknown("모르는 식: " + out[out.index("${{"):].split("\n")[0])
    return out


# @pure combos
# 역할: strategy 묶음에서 matrix 의 모든 짝을 GitHub 의 차례로 낸다
# 종류: 조립/release
# 예: ["matrix:", "  os: [a, b]"] → [{"os": "a"}, {"os": "b"}]
def combos(lines):
    plan = mapping(lines)
    value, rows = plan.get("matrix", ("", []))
    if set(plan) - {"fail-fast", "max-parallel", "matrix"} or value or not rows:
        raise Unknown("strategy 의 모양")
    out = [{}]
    for key, (value, body) in mapping(rows).items():
        inline = re.match(r"^\[(.+)\]\s*(?:#.*)?$", value)
        if not inline or body:
            raise Unknown("matrix 의 " + key)
        out = [dict(combo, **{key: scalar(v.strip())}) for combo in out for v in inline.group(1).split(",")]
    return out


# @pure step_of
# 역할: 단계 하나를 맥에서 돌 모양으로 바꾼다 (리눅스에서만 도는 단계는 없음, checkout 은 깊이)
# 종류: 변환/release
# 예: ["name: 보기", "run: ls"], {} → {"name": "보기", "run": "ls"}
def step_of(lines, combo):
    step = mapping(lines)
    cond = re.sub(r"^\$\{\{\s*(.*?)\s*\}\}$", r"\1", text(*step["if"]).strip()) if "if" in step else ""
    if re.match(r"^runner\.os == 'Linux'(?:$| && )", cond) and "||" not in cond:
        return None
    if cond not in ("", "runner.os == 'macOS'"):
        raise Unknown("if: " + cond)
    if "uses" in step:
        action, extra = text(*step["uses"]), mapping(step.get("with", ("", []))[1])
        if not action.startswith("actions/checkout@") or cond or step.get("with", ("", []))[0] or set(step) - {"name", "uses", "with"}:
            raise Unknown("uses: " + action)
        if set(extra) - {"fetch-depth"}:
            raise Unknown("checkout 의 " + " · ".join(sorted(extra)))
        return {"depth": int(text(*extra["fetch-depth"])) if extra else 1}
    if set(step) - {"name", "if", "run"} or "run" not in step:
        raise Unknown("단계의 " + " · ".join(sorted(set(step) - {"name", "if", "run"})) + " (" + step.get("name", ("이름 없음", []))[0] + ")")
    run = fill(text(*step["run"]), combo)
    if INSTALL.search(run):
        raise Unknown("설치 명령: " + INSTALL.search(run).group(0))
    return {"name": fill(text(*step["name"]), combo) if "name" in step else "Run " + run.split("\n")[0], "run": run}


# @pure job_units
# 역할: 작업 하나에서 맥 러너로 가는 묶음들을 뽑는다
# 종류: 변환/release
# 예: "a", ["runs-on: ubuntu-latest"] → []
def job_units(job_id, lines):
    job, out = mapping(lines), []
    runner = text(*job.get("runs-on", ("", [])))
    if runner and "${{" not in runner and "macos" not in runner:
        return []
    for combo in combos(job["strategy"][1]) if "strategy" in job else [{}]:
        where = fill(runner, combo)
        if where and "macos" not in where:
            continue
        if where != "macos-latest" or set(job) - JOB_KEYS or "name" not in job:
            raise Unknown("작업 %s 의 %s" % (job_id, " · ".join(sorted(set(job) - JOB_KEYS)) or where or "runs-on"))
        if "if" in job and text(*job["if"]) != "github.event_name == 'pull_request'":
            raise Unknown("작업 %s 의 if: %s" % (job_id, text(*job["if"])))
        if "defaults" in job and [line for line in job["defaults"][1] if line.strip()] != ["run:", "  shell: bash"]:
            raise Unknown("작업 %s 의 defaults" % job_id)
        steps = [s for s in (step_of(item, combo) for item in sequence(job["steps"][1])) if s]
        if not steps or "depth" not in steps[0] or any("depth" in s for s in steps[1:]) or len(steps) < 2:
            raise Unknown("작업 %s 의 checkout 자리" % job_id)
        out.append({"job": fill(text(*job["name"]), combo), "depth": steps[0]["depth"], "shell": "bash" if "defaults" in job else "", "steps": steps[1:]})
    return out


# @pure units
# 역할: 워크플로 글에서 맥 러너로 가는 묶음(검사 하나씩)을 모두 뽑는다
# 종류: 변환/release
# 예: "jobs:\n  a:\n    runs-on: ubuntu-latest" → []
def units(source):
    top = mapping(source.replace("\r\n", "\n").split("\n"))
    if set(top) - TOP_KEYS:
        raise Unknown("맨 위의 " + " · ".join(sorted(set(top) - TOP_KEYS)))
    value, body = top.get("jobs", ("", []))
    if value:
        raise Unknown("jobs: " + value)
    return [unit for job_id, (_, lines) in mapping(body).items() for unit in job_units(job_id, lines)]


# @effect main
# 이유: 파일을 읽고 JSON 이나 까닭 한 줄을 찍는다
def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        source = sys.stdin.read() if argv[1] == "-" else open(argv[1], encoding="utf-8").read()
        found = units(source)
        if not found:
            raise Unknown("맥에서 도는 작업이 없다")
    except (Unknown, KeyError, ValueError, OSError) as why:
        print("mac-steps: 모르는 모양 — %s" % why, file=sys.stderr)
        return 3
    print(json.dumps(found, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
