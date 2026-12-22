"""How much of each dialogue prompt the bio blocks take.

Reads SkyrimNet's openrouter_input.log (or a rotated copy) and, for every
dialogue call (GenerateStreaming), finds the speaker's profile and SeverActions'
"## Additional Details" section, where every applied bio block renders as a
"### " heading - ours, SeverActions' and the player's alike. Reports, per
speaker, the latest call: how many blocks, their size, and their share of the
whole request; then the largest sections across all calls, so the blocks can be
weighed against everything else the prompt carries.

Tokens are estimated at four characters each. Good enough to compare before and
after; not a bill.

Usage:
    python -I tools/measure-bio-blocks.py <path to openrouter_input.log> [more logs...]
"""

import re
import sys
from collections import defaultdict

REQ = re.compile(r"^\[(\d{4}-\d\d-\d\d [\d:.]+)\] \[([a-z_]*)\] (\w+) request", re.M)
SPEAKER = re.compile(r"^## (.+?)'s Character Profile \(THIS IS WHO YOU ARE ROLEPLAYING AS\)", re.M)
HEADING = re.compile(r"^## (.+)$", re.M)


def requests(text):
    marks = list(REQ.finditer(text))
    for i, m in enumerate(marks):
        end = marks[i + 1].start() if i + 1 < len(marks) else len(text)
        yield m.group(1), m.group(2), m.group(3), text[m.start():end]


def sections(body):
    """(heading, size) for every '## ' section of a request."""
    heads = list(HEADING.finditer(body))
    for i, h in enumerate(heads):
        end = heads[i + 1].start() if i + 1 < len(heads) else len(body)
        yield h.group(1).strip(), end - h.start()


def blocks_of_speaker(body):
    sp = SPEAKER.search(body)
    if not sp:
        return None, 0, 0
    rest = body[sp.end():]
    nxt = HEADING.search(rest)
    if not nxt or not nxt.group(1).startswith("Additional Details"):
        return sp.group(1), 0, 0
    after = rest[nxt.end():]
    stop = HEADING.search(after)
    sec = after[: stop.start() if stop else len(after)]
    return sp.group(1), len(re.findall(r"^### ", sec, re.M)), len(sec)


def main(paths):
    latest = {}
    share = []
    sizes = defaultdict(list)
    calls = 0
    for p in paths:
        text = open(p, encoding="utf-8", errors="replace").read()
        for when, tag, kind, body in requests(text):
            if kind != "GenerateStreaming":
                continue
            who, n, size = blocks_of_speaker(body)
            if who is None:
                continue
            calls += 1
            latest[who] = (when, n, size, len(body))
            share.append(size / max(1, len(body)))
            for name, sz in sections(body):
                sizes[re.sub(r"^.+?'s |^.+? - ", "", name)].append(sz)

    print(f"{calls} dialogue calls with a speaker profile\n")
    print(f"{'speaker':28} {'last call':19} {'blocks':>6} {'chars':>7} {'~tokens':>8} {'of call':>8}")
    for who, (when, n, size, total) in sorted(latest.items(), key=lambda kv: -kv[1][2]):
        print(f"{who[:28]:28} {when[:19]:19} {n:6} {size:7} {size // 4:8} {100 * size / max(1, total):7.1f}%")
    if share:
        print(f"\nblocks' mean share of a dialogue call: {100 * sum(share) / len(share):.1f}%")

    print("\nlargest sections, mean characters per dialogue call:")
    rows = sorted(((sum(v) / calls, k, len(v)) for k, v in sizes.items()), reverse=True)[:15]
    for mean, name, seen in rows:
        print(f"  {mean:8.0f}  ~{mean / 4:6.0f} tok  {name[:60]}  (in {seen} calls)")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    main(sys.argv[1:])
