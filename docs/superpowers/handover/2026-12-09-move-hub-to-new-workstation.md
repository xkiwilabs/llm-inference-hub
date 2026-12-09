# Handover: move the inference hub to the new workstation

From the session on the current hub machine (`fmhhs-tri-3109l`, Tailscale 100.127.175.6) to the
session on the new RTX Pro workstation. Written 2026-12-09.

## What Mike wants

- The new workstation becomes the inference hub.
- The old machine **keeps serving users until the new one is verified working**. Then Mike turns it off.
- Finish the piece 2 updates **on the new machine**. That means a fresh install on the pinned versions
  (vLLM v0.34.0, LiteLLM pinned by digest) rather than an in-place upgrade of the old hub.

## Read first

1. `CLAUDE.md`: the repo guide.
2. `docs/superpowers/specs/2026-12-07-hub-fixes-design.md`: the approved piece 2 design.
3. `docs/superpowers/plans/2026-12-07-hub-fixes.md`: its 9-task plan.
4. This note. Where it differs from the plan, follow this note.

## Ground rules (Mike's standing instructions)

- **Commits read as Mike's alone.** Never mention Claude, Claude Code or Anthropic in commit messages,
  and never add Co-Authored-By or "Generated with" trailers.
- **The settings file (`.env`) and its example are off-limits to tools.** A hook blocks commands that
  name them. Don't work around the hook: rewrite the command or hand it to Mike, e.g.
  `! sed -i 's/^X=.*/X=1/' .env`. Never paste secrets into chat, git or messages.
- **No Chinese-origin models** on MQ hardware.
- **Ask Mike before anything live or hard to undo:** starting or stopping the hub, touching the old
  machine, moving the database.
- Other GPU projects may share the new machine (on the old one: DecisiveLM, auris, xProcess). Check
  `nvidia-smi` before claiming GPU memory, and don't disturb them.

## The old hub as it runs today (the reference to match or beat)

| | |
|---|---|
| GPUs | 2× RTX PRO 6000 Blackwell Max-Q, 96 GB each. Driver 580.178.04 (CUDA 13.0) |
| `vllm-small` | `google/gemma-4-E4B-it` → client name `gemma-4-e4b`, GPU 0, `--gpu-memory-utilization 0.25`, max-model-len 131072, gemma4 tool + reasoning parsers, image `vllm-audio:cu130-nightly` (vLLM 0.19, April 2026) |
| `vllm-large` | `google/gemma-4-26B-A4B-it` → `gemma-4-26b-a4b` (also `default`), GPU 1, TP1, **0.85** (raised from 0.65 today, see below), max-model-len 131072, `--kv-cache-dtype fp8`, stock `vllm-openai:cu130-nightly` |
| litellm | `ghcr.io/berriai/litellm:main-latest`, actually 1.82.6. The plan pins it by digest `sha256:7c311546c25e7bb6e8cafede9fcd3d0d622ac636b5c9418befaa32e85dfb0186` |
| Retired aliases | `small`/`large`, hidden, sunset 2027-02-27, with deprecation headers |
| DecisiveLM | Pass-through route **is configured**. The DecisiveLM server runs on the *old* machine (GPU 0) |
| Users | 11 virtual keys in Postgres. The database is about 7 GB, mostly spend logs |

## What happened today: changes to the plan

The old hub went unusable for long requests. One user's batch job (about 10k-token prompts, 4,500
requests in 3 hours) kept the 26B full. Mike's 64k-token Claude Code requests then waited until they
timed out, and the gateway didn't fall back because the 26B was "healthy". Findings:

1. **At 0.65 the 26B had only 70,240 KV tokens** (fp8, 131072 context), so about 4 requests at once and
   one long one. **At 0.85 it has 236,208**, measured from the vLLM startup log. On a card the 26B has
   to itself, use 0.85, not the plan's 0.65. Update Task 2's two-card layout rule, its tests, and
   `docs/04`. Do not trust `vllm:kv_cache_usage_perc` for Gemma 4: it showed 3–9% while the cache was full.
2. **Per-key concurrency limits.** Commit `839c540` added `./hub limit-key <name> <n|off>`, which sets
   LiteLLM `max_parallel_requests` on a key. The user `Jonathan` is at 2. Add to the plan:
   - give new keys a default limit (suggested 4; `add-key` takes an override);
   - test `limit-key` with the fake-curl fixtures from Task 5. It went in without a test.
3. **The key commands now use `/health/liveliness`** (also `839c540`). The model-probing `/health`
   timed out on a busy model and made `add-key` claim the gateway was down. Task 5 should add a test
   for it, and `status.sh` needs the same fix (already in the plan).
4. **The docs still name `gemma-4-12b` as the 160GB+ second model**, but Mike chose the E4B. This
   affects `README.md`, `docs/02`, `03` and `05`, and `examples/audio.py` and `examples/multimodal.py`.
   The announcement links to `docs/02`, so fix this early, not at the end of the plan.

## The plan on the new machine

- **Hardware first.** Run the piece 2 detection (Task 2) against the real GPUs and pick the layout from
  its rules. Tell Mike what was detected. If the GPUs differ from 2×96 GB, measure, don't assume.
- **Tasks 1–6** run as written, plus the changes above.
- **Tasks 7–8.** There's no live hub on the new machine yet, so the "keep away from the live hub"
  workarounds (port 8021/8031, separate compose project) aren't needed there. Run the checks against
  the real install. **Still never touch the old machine.**
- **Task 9 becomes the cutover below**, not an in-place upgrade.

## Cutover (each step needs Mike's go-ahead)

1. **Settings.** Mike copies the old settings file to the new machine himself, keeping the same master
   key. Then run setup there and review what it would change.
2. **Users' keys.** Recommended: the old session dumps the LiteLLM database (`pg_dump` inside the old
   postgres container) and the new session restores it. Users then keep their keys, limits and usage
   history, and only the address changes. The alternative is fresh keys for all 11 users.
3. **Verify the new hub.** Run `tests/smoke.sh` against it with a real key: every name, all three
   routes, streaming, deprecation headers. Also check audio on the E4B, tool calls, a long (60k+)
   request on the 26B, and `default` falling back while the 26B is stopped.
4. **Switch users over.** Users change their base URL to the new machine's address. Decide with Mike
   whether to use the Tailscale name or the IP. Update the announcement before it goes out.
5. **Turn off the old hub.** On the old machine only, `./hub stop`, done by the old session or by Mike
   after he confirms. Keep its data until the new hub has run cleanly for a while.

## Open decisions for Mike

- **DecisiveLM** runs on the old machine. Options:
  - point the new hub's `DECISIVELM_URL` at the old machine over Tailscale (works only while it's on);
  - move DecisiveLM too;
  - drop the route for now.
- **Keys:** migrate the database (recommended) or reissue.
- **The address users will use.**
- Still open from before: Native vs Subagent-driven execution for the plan, and the plan's 2×48 GB
  ruling (E4B only).

## Talking to the old session

The old session is `llm-inference-hub-b9` on `fmhhs-tri-3109l`. Sessions on different machines can
message each other only when Remote Control is on in both (`/remote-control`). Until then, Mike relays,
and decisions go in this file or in commits.

Ask the old session for anything that has to happen on the old machine: the database dump, live
facts, the final stop.
