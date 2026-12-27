#!/bin/sh
# Self-check for plugins/fluent-korean/hooks/concise-reminder.sh. Run: sh tests/hook_test.sh  (exit 0 = all pass)
H=$(cd "$(dirname "$0")/.." && pwd)/plugins/fluent-korean/hooks/concise-reminder.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home/.claude" "$T/proj"
python3 - "$T" "$H" <<'PY'
import json, re, sys
d, h = sys.argv[1], open(sys.argv[2]).read()
def w(name, recs): open(f'{d}/{name}.jsonl', 'w').write('\n'.join(json.dumps(r, ensure_ascii=False, separators=(',', ':')) for r in recs) + '\n')
S = {"type": "attachment", "attachment": {"type": "output_style", "style": "fluent-korean:fluent-korean-concise"}}
U = {"type": "user", "origin": {"kind": "human"}, "message": {"content": "이거 왜 영어로 쓰지?"}}
EN = {"type": "assistant", "message": {"content": [{"type": "text", "text": "I fixed the black-text problem in the board's method figure and redeployed it."}]}}
KO = {"type": "assistant", "message": {"content": [{"type": "text", "text": "보드 그림의 검은 글자 문제를 고쳤습니다."}]}}
# the texts the hook already sent on an earlier prompt: the concise reminder plus the line, or the line alone
KOLINE = re.search(r'ko\) lang_line="([^"]*)"', h).group(1)
BOTH = re.search(r'concise="([^"]*)"', h).group(1) + ' ' + KOLINE
L = lambda t: {"type": "attachment", "isSidechain": False, "attachment": {"type": "hook_additional_context", "content": [t], "hookName": "UserPromptSubmit", "hookEvent": "UserPromptSubmit"}}
CRON = {"type": "session_cron_carry", "tasks": [], "otherArmed": [{"id": "c1", "cron": "34 * * * *", "prompt": "매시 상태 보고"}]}
w('seen', [S, CRON, U, KO, L(BOTH)])
w('seen_line', [S, U, KO, L(KOLINE)])
w('seen_both_line', [S, U, KO, L(BOTH), L(KOLINE)])
w('seen_en', [S, U, EN, L(BOTH)])
P = lambda t: {"type": "user", "origin": {"kind": "human"}, "message": {"content": t}}
w('letter', [S, U, KO, P("A")])
w('en_user', [S, U, KO, P("please fix the figure and tell me when it is done")])
QK = {"type": "assistant", "message": {"content": [{"type": "text", "text": "맞습니다. 고친 메시지를 클립보드에 넣었습니다.\n\n> Hi Alex, sharing this in case your team uses the same tool: from next week, the beta needs a verified account.\n>\n> I tried it, and verification does go through with a personal account. How is your team planning to handle this?"}]}}
w('seen_quote', [S, U, QK, L(BOTH)])
DL = L("간결하게 답합니다. 사용자에게 쓰는 글(CLI 답변)의 언어: 한국어. 직전에 사용자에게 쓴 글이 영어였습니다(「I fixed the black-text problem…」). 사용자가 직접 입력한 마지막 메시지가 한국어였으므로, 이번 응답과 중간 보고는 한국어로 씁니다.")
w('told_en', [S, U, EN, DL])
w('compacted', [S, U, KO, L(BOTH), {"type": "system", "subtype": "compact_boundary", "content": "Conversation compacted"}])
PY
EN="I fixed the black-text problem in the board's method figure and redeployed it to all hosts."
TN='<task-notification>
<summary>Background command "x" completed</summary>
</task-notification>'
fail=0
check() { # label transcript event reply-lang prompt last-message expected-substring|-
  P=$(python3 -c 'import json,sys;print(json.dumps({"session_id":"s1","prompt_id":"q1","transcript_path":sys.argv[1],"hook_event_name":sys.argv[2],"prompt":sys.argv[3],"last_assistant_message":sys.argv[4]},ensure_ascii=False))' "$2" "$3" "$5" "$6")
  out=$(HOME="$T/home" CLAUDE_PROJECT_DIR="$T/proj" TMPDIR="$T" CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_PLUGIN_OPTION_REPLY_LANG="$4" FLUENT_KOREAN_REPLY_LANG= sh "$H" "$3" <<EOT
$P
EOT
)
  if [ "$7" = - ]; then [ -z "$out" ]; elif [ "${7#!}" != "$7" ]; then [ -n "$out" ] && case $out in *"${7#!}"*) false ;; *) true ;; esac; else printf '%s' "$out" | python3 -c 'import json,sys;json.load(sys.stdin)' 2>/dev/null && case $out in *"$7"*) true ;; *) false ;; esac; fi
  if [ $? -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1: ${out:-<none>}"; fail=1; fi
}
check "owner-typed prompt: reminder and line" "$T/seen.jsonl" UserPromptSubmit 한국어 "그림 다시 봐줘" "" "필요한 내용만 전달합니다. 사용자에게 쓰는 글(CLI 답변)의 언어: 한국어. 사용자가"
check "peer message, same text already given: silent" "$T/seen.jsonl" UserPromptSubmit 한국어 "Another Claude session sent a message: status?" "" -
check "scheduled prompt, same text already given: silent" "$T/seen.jsonl" UserPromptSubmit 한국어 "매시 상태 보고" "" -
check "task notification, same line already given: silent" "$T/seen_line.jsonl" UserPromptSubmit 한국어 "$TN" "" -
check "task notification after reminder and line: silent" "$T/seen.jsonl" UserPromptSubmit 한국어 "$TN" "" -
check "peer message after reminder and line, then the line alone: silent" "$T/seen_both_line.jsonl" UserPromptSubmit 한국어 "Another Claude session sent a message: status?" "" -
check "owner-typed prompt after reminder and line: reminder and line" "$T/seen_both_line.jsonl" UserPromptSubmit 한국어 "다음은?" "" "간결하게 답합니다."
check "peer message after the line alone: reminder and line" "$T/seen_line.jsonl" UserPromptSubmit 한국어 "Another Claude session sent a message: status?" "" "간결하게 답합니다."
check "peer message after a compaction: reminder and line" "$T/compacted.jsonl" UserPromptSubmit 한국어 "Another Claude session sent a message: status?" "" "한국어였으므로"
check "peer message after an English reply: drift line" "$T/seen_en.jsonl" UserPromptSubmit 한국어 "Another Claude session sent a message: status?" "" "직전에 사용자에게 쓴 글이 영어였습니다"
check "no reply_lang: reminder as before" "$T/seen.jsonl" UserPromptSubmit "" "Another Claude session sent a message: status?" "" "간결하게 답합니다."
check "tool batch: reminder and line as before" "$T/seen.jsonl" PostToolBatch 한국어 "" "" "한국어였으므로"
check "Korean reply quoting an English draft: no drift line" "$T/seen_quote.jsonl" UserPromptSubmit 한국어 "다음은?" "" "!직전에 사용자에게 쓴 글이 영어였습니다"
check "tool batch after the slip was already named: no second drift line" "$T/told_en.jsonl" PostToolBatch 한국어 "" "" "!직전에 사용자에게 쓴 글이 영어였습니다"
DRAFT="동료에게 보낼 초안입니다.

Hi Alex, thanks for the quick review. I reran the two missing rows and attached the numbers; the gap holds at about two points. Could you check the caption before Friday?"
check "English draft with one Korean line: no block" "$T/seen.jsonl" Stop 한국어 "" "$DRAFT" -
check "terse Korean table reply: no block" "$T/seen.jsonl" Stop 한국어 "" "배포 결과입니다.

| host | sha | 상태 |
|---|---|---|
| wmac | 7df8aac8 | 반영됨 |
| pmac | 7df8aac8 | 반영됨 |
| lmd42 | 7df8aac8 | 반영됨 |

- settings: 동일" -
check "terse Korean bullets: no block" "$T/seen.jsonl" Stop 한국어 "" "- wmac: rich
- PR #77: 머지함
- PR #68: 대기 중
- lmd42: 반영됨" -
check "English reply with one Korean word: block" "$T/seen.jsonl" Stop 한국어 "" "I fixed the figure in the 보드 page and redeployed it to all three hosts; the black text is gone now." '"decision":"block"'
check "English reply quoting a Korean phrase: block" "$T/seen.jsonl" Stop 한국어 "" "I took \"설치해\" to mean install everything except one folder, and installed the rest in the new folder." '"decision":"block"'
check "English final reply: block" "$T/seen.jsonl" Stop 한국어 "" "$EN" '"decision":"block"'
MAIL="동료에게 보낼 메일 초안입니다.

---
Hi Alex, thanks for the quick review. I reran the two missing rows and attached the numbers; the gap holds at about two points. Could you check the caption before Friday?
---

제목은 그대로 두었습니다."
check "English body between --- lines, Korean framing: no block" "$T/seen.jsonl" Stop 한국어 "" "$MAIL" -
check "English between --- lines and English outside: block" "$T/seen.jsonl" Stop 한국어 "" "$EN
---
Hi Alex, the numbers are attached.
---" '"decision":"block"'
check "English final reply after an option letter: block" "$T/letter.jsonl" Stop 한국어 "" "$EN" '"decision":"block"'
check "English final reply after an English sentence: no block" "$T/en_user.jsonl" Stop 한국어 "" "$EN" -
# The counter and the payload copy live in the plugin's data folder, made when missing, and a new prompt clears week-old ones
D="$T/data"; mkdir -p "$T/tmp"
for ev in PostToolBatch UserPromptSubmit; do
  printf '{"session_id":"s9","prompt_id":"q1","transcript_path":"%s","hook_event_name":"%s","prompt":"x"}' "$T/seen.jsonl" $ev | HOME="$T/home" CLAUDE_PROJECT_DIR="$T/proj" TMPDIR="$T/tmp" CLAUDE_PLUGIN_DATA="$D" CLAUDE_PLUGIN_OPTION_PTB_EVERY=5 CLAUDE_PLUGIN_OPTION_REPLY_LANG=한국어 CLAUDE_CODE_ENTRYPOINT=cli sh "$H" $ev 2>>"$T/err" >/dev/null
  [ $ev = PostToolBatch ] && mkdir -p "$D" && touch -t 202001010000 "$D/fluent-korean-ptb-old" "$D/other" && touch "$D/fluent-korean-ptb-new"
done
got=$(ls "$D" "$T/tmp" | tr '\n' ' ')$(cat "$T/err")
if [ "$got" = "$D: fluent-korean-ptb-new fluent-korean-ptb-s9 other  $T/tmp: " ]; then echo "ok   state in the plugin data folder, week-old files cleared"; else echo "FAIL state files: $got"; fail=1; fi
exit $fail
