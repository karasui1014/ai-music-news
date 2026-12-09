#!/bin/bash
# スタジオネクストのツール紹介ノートに、コメント（返信）がついたら知らせる。
#
# - history.tsv にある、ここ30日のノートを1つずつ見に行く（Substack の公開API。ログイン不要）
# - カラスイさん本人以外のコメントで、まだ知らせていないものがあれば
#     ・お知らせは Claude Duet が受け持つ（Duet が @karasui のノートを見回る）。ここでは通知しない
#       （NOTIFY_DISCORD=1 のときだけ、Discord のボット「チロル」から DM する）
#     ・~/Desktop/スタジオネクストのコメント.md に、名前・本文・リンクを書き足す
# - 知らせたコメントのIDは $DIR/seen-comments に残し、同じものを2回知らせない
#
# 1日に数回、launchd（com.karasui.studionext-comments）から動く。
# 手で動かすとき:  bash studio-next-comments.sh
# 2026-12-09 追加（12/8から各ノートの最後に問いかけを入れたため）

DIR="${SN_DIR:-$HOME/Library/Application Support/studio-next}"
LOG="${SN_LOG:-$HOME/Library/Logs/studio-next.log}"
OUT="${SN_OUT:-$HOME/Desktop/スタジオネクストのコメント.md}"
SELF_ID=498038083   # カラスイさんの Substack ユーザーID（自分の返信は知らせない）
DISCORD_USER=1390118838842032138   # 知らせる相手（カラスイさんの Discord ユーザーID）
DAYS=${SN_DAYS:-30}

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') [コメント確認] $*" >> "$LOG"; }

[ -f "$DIR/history.tsv" ] || exit 0
curl -s -o /dev/null --max-time 10 https://substack.com || { log "つながらないので今回は見送り"; exit 0; }

result=$(DISCORD_USER="$DISCORD_USER" NOTIFY_DISCORD="${NOTIFY_DISCORD:-0}" /usr/bin/python3 - "$DIR" "$OUT" "$SELF_ID" "$DAYS" <<'PY'
import json, os, sys, time, datetime, urllib.request

d, out, self_id, days = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
DISCORD_USER = os.environ.get("DISCORD_USER", "")
seen_path = os.path.join(d, "seen-comments")
seen = set(open(seen_path).read().split()) if os.path.exists(seen_path) else set()
first_run = not os.path.exists(seen_path)

# 紹介IDからツール名を引く
names = {}
try:
    data = json.load(open(os.path.join(d, "intros.json")))
    for it in (data.get("items", []) if isinstance(data, dict) else data):
        names[it.get("id")] = it.get("title") or it.get("id")
except Exception:
    pass

since = (datetime.date.today() - datetime.timedelta(days=days)).isoformat()
notes = []
for line in open(os.path.join(d, "history.tsv")):
    p = line.rstrip("\n").split("\t")
    if len(p) >= 4 and p[0] >= since and p[3].isdigit():
        notes.append(p)

def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)

def jst(iso):
    try:
        t = datetime.datetime.fromisoformat(iso.replace("Z", "+00:00"))
        return (t + datetime.timedelta(hours=9)).strftime("%m/%d %H:%M")
    except Exception:
        return iso[:16]

def walk(branches, out_list):
    for b in branches or []:
        c = b.get("comment") or (b if "body" in b else {})
        if c.get("id"):
            out_list.append(c)
        walk(b.get("descendantComments") or b.get("children"), out_list)

new = []
for date, iid, variant, nid in notes:
    try:
        data = get(f"https://substack.com/api/v1/reader/comment/{nid}/replies")
    except Exception:
        time.sleep(3)
        continue
    found = []
    walk(data.get("commentBranches"), found)
    for c in found:
        cid = str(c["id"])
        if cid in seen or c.get("user_id") == self_id:
            continue
        seen.add(cid)
        new.append({
            "note_date": date, "tool": names.get(iid, iid), "variant": variant,
            "name": c.get("name") or "だれか", "body": (c.get("body") or "").strip(),
            "date": jst(c.get("date") or ""),
            "url": f"https://substack.com/note/c-{cid}",
            "note_url": f"https://substack.com/note/c-{nid}",
        })
    time.sleep(1.5)   # Substack に負担をかけないよう、ゆっくり

with open(seen_path, "w") as f:
    f.write("\n".join(sorted(seen)) + "\n")

if new:
    head = not os.path.exists(out)
    with open(out, "a") as f:
        if head:
            f.write("# スタジオネクストのノートについたコメント\n\n新しいものが下に足されていきます。\n\n")
        for n in new:
            f.write(f"## {n['name']}さん（{n['date']}）\n")
            f.write(f"- ノート：{n['note_date']} の【{n['tool']}】（{n['variant']}）\n")
            f.write(f"- コメント：{n['url']}\n\n")
            f.write("> " + n["body"].replace("\n", "\n> ") + "\n\n")

# Discord のボット（チロル）から、カラスイさんへ DM で知らせる
def discord_dm(text):
    env = os.path.expanduser("~/.claude/channels/discord/.env")
    if not os.path.exists(env):
        return False
    token = ""
    for line in open(env):
        if line.startswith("DISCORD_BOT_TOKEN="):
            token = line.split("=", 1)[1].strip().strip('"')
    if not token:
        return False
    def call(url, payload):
        req = urllib.request.Request(url, data=json.dumps(payload).encode(), method="POST", headers={
            "Authorization": "Bot " + token, "Content-Type": "application/json",
            "User-Agent": "DiscordBot (studio-next, 1.0)"})
        with urllib.request.urlopen(req, timeout=20) as r:
            return json.load(r)
    try:
        ch = call("https://discord.com/api/v10/users/@me/channels", {"recipient_id": DISCORD_USER})
        for i in range(0, len(text), 1900):   # 1通は2000字まで
            call(f"https://discord.com/api/v10/channels/{ch['id']}/messages",
                 {"content": text[i:i + 1900], "flags": 4})   # 4 = リンクのプレビューを出さない
        return True
    except Exception:
        return False

sent = False
if new:
    parts = [f"💬 スタジオネクストのノートにコメントが{len(new)}件つきました！"]
    for n in new:
        body = n["body"] if len(n["body"]) <= 300 else n["body"][:300] + "…"
        parts.append(f"\n**{n['name']}さん**（{n['date']}）\n【{n['tool']}】のノートへ\n> " +
                     body.replace("\n", "\n> ") + f"\n返信はこちら → {n['url']}")
    # 12/09 カラスイさん「Discordではなく Claude Duet で知らせて」→ Duet が見張るので、ここでは送らない。
    # Discord に戻すときは NOTIFY_DISCORD=1 で動かす。
    if os.environ.get("NOTIFY_DISCORD") == "1":
        sent = discord_dm("\n".join(parts))

# 1行目：件数、2行目：通知に出す一言、3行目：Discord に送れたか
print(len(new))
if new:
    n = new[0]
    body = n["body"].replace("\n", " ").replace('"', "'")
    print(f"{n['name']}さん：{body[:40]}")
    print("discord-ok" if sent else "discord-ng")
PY
)

count=$(echo "$result" | head -n 1)
msg=$(echo "$result" | sed -n 2p)
if [ -n "$count" ] && [ "$count" -gt 0 ] 2>/dev/null; then
  log "💬 新しいコメント ${count}件"
  if [ "$count" -gt 1 ]; then title="💬 コメントが${count}件つきました"; else title="💬 コメントがつきました"; fi
  msg=${msg//\\/}
  if echo "$result" | grep -q '^discord-ok$'; then
    log "Discord に DM しました"
  else
    log "デスクトップのメモに書きました（お知らせは Claude Duet から）"
  fi
else
  log "新しいコメントなし"
fi
