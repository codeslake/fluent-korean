#!/bin/sh
# Output-style frontmatter has no per-turn reminder field, so a plugin style only gets
# the generic "<name> output style is active" line. This adds, in Korean, the reminder the
# built-in Concise style sends each turn, and only while a fluent-korean *-concise style is active.
# The plugin option reply_lang (settings.json "pluginConfigs", read from user settings only)
# adds one line naming the language of text written for the user, under a fluent-korean
# style only; unset, nothing about language is added. FLUENT_KOREAN_REPLY_LANG in "env" is
# still read when the option is unset.
event=$1
skip=
input=$(cat)

# Built-in style reminders skip subagents. Only the top-level keys are checked:
# tool_calls carries nested tool inputs that may hold their own "agent_id".
case ${input%%'"tool_calls"'*} in *'"agent_id"'*) exit 0 ;; esac

# The hook's files live in the plugin's data folder ($TMPDIR on a Claude Code that sets none). A
# session leaves its counter behind and a killed run its payload copy, so a new prompt clears the
# week-old ones.
dir=${CLAUDE_PLUGIN_DATA:-${TMPDIR:-/tmp}}; [ -d "$dir" ] || mkdir -p "$dir"
if [ "$event" = UserPromptSubmit ] && [ -n "${CLAUDE_PLUGIN_DATA:-}" ]; then
  find "$dir" -type f -name 'fluent-korean-*' -mtime +7 -exec rm -f {} + 2>/dev/null
fi

# Plugin option ptb_every: remind on every Nth tool batch of a prompt (1, the default, is
# every batch, as the built-in Concise style does; 0 is never). Nothing can change between
# batches of one turn, so a larger N cuts repeated context.
every=$(printf '%s' "${CLAUDE_PLUGIN_OPTION_PTB_EVERY:-1}" | tr -cd 0-9); every=${every:-1}
if [ "$event" = PostToolBatch ] && [ "$every" -eq 0 ]; then
  skip=1
elif [ "$event" = PostToolBatch ] && [ "$every" -ne 1 ]; then
  k=${input#*'"session_id"'}; k=${k#*'"'}; k=$(printf '%s' "${k%%'"'*}" | tr -cd 'A-Za-z0-9-')
  q=${input#*'"prompt_id"'}; q=${q#*'"'}; q=$(printf '%s' "${q%%'"'*}" | tr -cd 'A-Za-z0-9-')
  cf="$dir/fluent-korean-ptb-$k"
  read -r cq cn 2>/dev/null < "$cf"
  [ "$cq" = "$q" ] && n=$((cn + 1)) || n=1
  echo "$q $n" > "$cf"
  [ $((n % every)) -eq 0 ] || skip=1
fi

# Output-style frontmatter cannot carry hooks and the hook payload/env carry no style. The
# session's own transcript records the active style (an output_style attachment per request),
# so two sessions of one project can run different styles: the latest one wins. Before the
# first record lands (a session's first prompt), the settings files /config writes, nearest
# first.
# shortcut: misses a style set only via --settings or managed policy on that first prompt.
tp=${input#*'"transcript_path"'}; tp=${tp#*'"'}; tp=${tp%%'"'*}
style=$(tail -c 3000000 "$tp" 2>/dev/null | grep -o '"type": *"output_style", *"style": *"[^"]*"' | tail -1)
[ -n "$style" ] || for f in "${CLAUDE_PROJECT_DIR:-.}/.claude/settings.local.json" "${CLAUDE_PROJECT_DIR:-.}/.claude/settings.json" "$HOME/.claude/settings.local.json" "$HOME/.claude/settings.json"; do
  style=$(grep -o '"outputStyle" *: *"[^"]*"' "$f" 2>/dev/null) && break
done

# Quotes and backslashes would break the JSON below. The language line belongs to the
# fluent-korean styles only: under any other style it is never added.
lang=$(printf '%s' "${CLAUDE_PLUGIN_OPTION_REPLY_LANG:-${FLUENT_KOREAN_REPLY_LANG:-}}" | tr -d '"\\')
case $style in *'"fluent-korean:'*) ;; *) lang= ;; esac
lang_line=; drift=; last=; given=
# Conditional on the user's own language, so a question typed in another language still
# gets an answer in that language. The prefix up to "언어" stays fixed: measurement keys on it.
[ -n "$lang" ] && lang_line="사용자에게 쓰는 글(CLI 답변)의 언어: 사용자가 직접 입력한 마지막 메시지를 ${lang}로 썼다면 ${lang}로 씁니다. 알림이나 다른 세션의 메시지로 시작된 턴에도 이 기준을 따릅니다. 코드, 주석, 커밋 메시지, 다른 사람에게 보내는 글에는 적용하지 않습니다."

# The model misjudges "the user's last typed message" when the text right before its reply is
# English (a notification, a peer message, hook feedback, a skill body), so the hook decides it
# from the transcript: the last prompt whose origin is "human" (typed or queued by the user;
# plugin, peer and notification prompts carry their own origin kind, and the hook payload does
# not say which one it is). The prompt being submitted is not in the transcript yet, so a
# UserPromptSubmit sees the previous one, which is what "last typed" means until it lands.
# Once one user-facing text slips into English the next ones follow it about half the time,
# and the standing line does not break that (measured: 46% English after an English text with
# the line in between, 9% after a Korean one), so an English last text is quoted back.
# shortcut: Hangul detection only, so this applies when the language is 한국어; any other value
# keeps the conditional line.
# A program, not a person, reads an Agent SDK or -p session's reply: the Korean default and the
# Stop rewrite would corrupt its result, so only the conditional line applies there.
sdk=; case ${CLAUDE_CODE_ENTRYPOINT:-} in sdk-*) sdk=1 ;; esac
if [ "$lang" = 한국어 ] && [ -z "$sdk" ]; then
  # The payload goes to a file: a tool batch can carry megabytes of output.
  pf=$(mktemp "$dir/fluent-korean-payload.XXXXXX") && printf '%s' "$input" > "$pf"
  got=$(python3 -I - "$tp" "$pf" 2>/dev/null <<'PY'
import json, os, re, sys
def lang(t):
    # code, links, paths, data: URIs and long base64 runs carry no language; nor does quoted text
    # (a > line, a "phrase") or text set between two --- lines, such as a draft written for someone else
    t = re.sub(r'```.*?```|^[ \t]*---+[ \t]*$.*?^[ \t]*---+[ \t]*$|^[ \t]*>.*$|"[^"\n]*"|“[^”\n]*”|`[^`]*`|https?://\S+|data:[^\s)]+|[A-Za-z0-9+/=]{40,}|(?:~|/)[\w./-]+', ' ', t, flags=re.S | re.M)
    h, a = len(re.findall('[가-힣]', t)), len(re.findall('[A-Za-z]', t))
    return ('ko' if h else ('other' if a else None)), t, h, a
def koline(s):  # a line holding a Korean sentence, not one Korean word in English prose
    return any(len(re.findall('[가-힣]', x)) >= 8 for x in s.splitlines())
def text(c):
    return c if isinstance(c, str) else ''.join(b.get('text', '') for b in (c or []) if isinstance(b, dict) and b.get('type') == 'text')
p = sys.argv[1]; rec = drift = fb = None
try:
    size = os.path.getsize(p)
except OSError:
    print('none|||'); sys.exit()
for start in (max(0, size - 1000000), 0):
    with open(p, 'rb') as f:
        f.seek(start); lines = f.read().decode('utf-8', 'replace').splitlines()
    for l in reversed(lines):
        if rec and drift is not None: break
        try: r = json.loads(l)
        except ValueError: continue
        if not isinstance(r, dict) or r.get('isSidechain'): continue
        m = (r.get('message') or {}).get('content')
        if fb is None and not rec and r.get('type') == 'user' and text(m).startswith('Stop hook feedback:'): fb = text(m)
        # a slip is named once: a drift line given after the reply means the model has it already
        if drift is None and r.get('type') == 'attachment' and '직전에 사용자에게 쓴 글이 영어였습니다' in str((r.get('attachment') or {}).get('content') or ''): drift = ''
        if drift is None and r.get('type') == 'assistant':
            ts = [b.get('text', '') for b in (m or []) if isinstance(b, dict) and b.get('type') == 'text' and b.get('text', '').strip()]
            if ts:
                g, s, h, a = lang(ts[-1])
                drift = re.sub(r'[\x00-\x1f"\\|]', ' ', ' '.join(s.split()))[:60] if not (koline(s) or h >= a * 0.2) and a >= 20 else ''
        if not rec and r.get('type') == 'user' and (r.get('origin') or {}).get('kind') == 'human':
            s = text(m)
            # a side agent's note forwarded by the user: only the words typed after the quoted lines
            if s.startswith('Here is a note offered by a side agent'):
                s = '\n'.join(x for x in s.splitlines()[1:] if not x.startswith('>'))
            if s.strip() and not s.lstrip().startswith(('<', '/')):
                # an option letter or a word or two ("A", "resume") names no language: look further back
                g, s, h, a = lang(s)
                if h or len(re.findall('[A-Za-z]{2,}', s)) >= 3: rec = g
    if rec or start == 0: break
try:
    pl = json.load(open(sys.argv[2]))
except (OSError, ValueError): pl = {}
# A final reply that came out in English is caught before the turn ends, not only named on the
# next prompt: the owner reads it now. stop_hook_active is set after ANY Stop
# block, another plugin's too, so this reply is the rewrite only when the latest block this turn was ours.
final = ''
try:
    if pl.get('hook_event_name') == 'Stop' and not (pl.get('stop_hook_active') and fb and '최종 답변이 영어' in fb):
        t = '\n'.join(x for x in str(pl.get('last_assistant_message') or '').splitlines() if not x.lstrip().startswith('>'))
        g, s, h, a = lang(t)
        if a >= 40 and not (koline(s) or h >= a * 0.2): final = 'en'  # one Korean sentence marks English the user asked for
except AttributeError: pass
def sched(txt):  # the text of a scheduled task (CronCreate, or a task carried into the session), as in explainer's reader-screen.sh
    k = json.dumps(txt, ensure_ascii=False)[1:-1].encode()
    hit = lambda b: b'"prompt":"' + k + b'"' in b or b'"prompt": "' + k + b'"' in b
    try:
        with open(p, 'rb') as f:
            if any(hit(l) for l in f if b'"name":"CronCreate"' in l or b'"name":"ScheduleWakeup"' in l or b'"type":"session_cron_carry"' in l): return True
    except OSError: pass
    try: return hit(open(os.path.join(os.environ.get('CLAUDE_PROJECT_DIR') or '.', '.claude', 'scheduled_tasks.json'), 'rb').read())
    except OSError: return False
def said():  # the last UserPromptSubmit language line the model got since its context started
    try:
        with open(p, 'rb') as f: b = f.read()
    except OSError: return ''
    lo, end, mark = max(0, b.rfind(b'"subtype":"compact_boundary"')), len(b), '(CLI 답변)의 언어'
    global given  # the concise reminder already reached this context, so a line alone can stand for both
    given = '1' if b.find('간결하게 답합니다.'.encode(), lo) >= 0 else ''
    while True:
        i = b.rfind(mark.encode(), lo, end)
        if i < 0: return ''
        end, e = b.rfind(b'\n', 0, i) + 1, b.find(b'\n', i)
        if b'"hook_additional_context"' not in b[end:e if e >= 0 else None]: continue  # request blobs carry the line too
        try: r = json.loads(b[end:e if e >= 0 else None])
        except ValueError: continue
        a = r.get('attachment') or {}
        if a.get('type') == 'hook_additional_context' and a.get('hookName') == 'UserPromptSubmit' and not r.get('isSidechain'):
            return next((x for x in a.get('content') or [] if mark in x), '')
# A prompt the owner did not type (a task notification, a peer or plugin message, a scheduled
# prompt; told apart as in explainer's reader-screen.sh) gets the line only when it differs from the last one
# the model got: a lead woken thousands of times a day otherwise reads the same line each time.
last = given = ''
try:
    txt = str(pl.get('prompt') or '').lstrip()
    if pl.get('hook_event_name') == 'UserPromptSubmit' and txt:
        last = said()
        if last and not (txt.startswith(('<', '[SYSTEM NOTIFICATION')) or re.match(r'(Another Claude session|The \S+ plugin) sent a message', txt) or sched(txt)): last = ''
except AttributeError: pass
print('%s|%s|%s|%s|%s' % (rec or 'none', drift or '', final, given, last))
PY
)
  rm -f "$pf"
  rec=${got%%|*}; rest=${got#*|}; drift=${rest%%|*}; rest=${rest#*|}; final=${rest%%|*}; rest=${rest#*|}; given=${rest%%|*}; last=${rest#*|}
  case $rec in
    none|'') lang_line="사용자에게 쓰는 글(CLI 답변)의 언어: 한국어. 이 세션에서 사용자가 직접 입력한 문장이 아직 없으므로, 이번 응답과 중간 보고는 한국어로 씁니다. 직전 입력이 알림, 다른 세션의 메시지, hook 피드백, 스킬 본문처럼 영어로 되어 있어도 같습니다. 코드, 주석, 커밋 메시지, 다른 사람에게 보내는 글에는 적용하지 않습니다." ;;
    ko) lang_line="사용자에게 쓰는 글(CLI 답변)의 언어: 한국어. 사용자가 직접 입력한 마지막 메시지가 한국어였으므로, 이번 응답과 중간 보고는 한국어로 씁니다. 직전 입력이 알림, 다른 세션의 메시지, hook 피드백, 스킬 본문처럼 영어로 되어 있어도 같습니다. 코드, 주석, 커밋 메시지, 다른 사람에게 보내는 글에는 적용하지 않습니다." ;;
  esac
  base=$lang_line
  case $rec in none|''|ko) [ -n "$drift" ] && lang_line="${lang_line%%.*}. 직전에 사용자에게 쓴 글이 영어였습니다(「${drift}…」). ${lang_line#*. }" && skip= ;; *) drift= ;; esac
fi

if [ "$event" = Stop ]; then
  case $rec in none|''|ko) [ "$final" = en ] && printf '{"decision":"block","reason":"%s"}\n' "방금 사용자에게 쓴 최종 답변이 영어입니다. ${base#*. } 사용자가 요청한 영어 글이나 다른 사람에게 보낼 글이면 그대로 두고, 그것이 무엇인지 밝히는 한국어 한 줄만 붙입니다. 그렇지 않으면 같은 내용을 한국어로 다시 써서 답합니다. 코드, 명령, 식별자, 인용문은 원래 형태로 둡니다." ;; esac
  exit 0
fi

emit() { printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"%s"}}\n' "$event" "$1"; }
# On a prompt the owner did not type, nothing to add when the model's last line already ends with
# this language line and the concise reminder, if any, reached its context: a task-notification turn
# gets the line alone, so comparing whole texts re-sent the line on every alternation.
same() {
  [ "$event" = UserPromptSubmit ] && [ -z "$drift" ] && [ -n "$last" ] && [ -n "$lang_line" ] || return 1
  case $last in *"$lang_line") ;; *) return 1 ;; esac
  [ "$1" = "$lang_line" ] || [ -z "$concise" ] || [ -n "$given" ]
}

# Built-in reminders also skip a turn woken by a background-task notification, which still
# fires UserPromptSubmit with the notification as its prompt. The language line does not:
# such a turn answers the user too, though only when the line changed (see same above).
case $input in *'"prompt"'*':'*'"<task-notification>'*)
  [ -n "$lang_line" ] && ! same "$lang_line" && emit "$lang_line"
  exit 0 ;;
esac

concise=
case $style in *fluent-korean*-concise'"') concise="간결하게 답합니다. 결과를 먼저 밝히고, 서두와 작업 과정에 대한 서술은 생략하며, 사용자에게 필요한 내용만 전달합니다." ;; esac

[ -n "$skip" ] && exit 0
msg="$concise${concise:+${lang_line:+ }}$lang_line"
[ -n "$msg" ] && ! same "$msg" && emit "$msg"
exit 0
