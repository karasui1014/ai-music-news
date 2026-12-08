#!/bin/bash
# スタジオネクストのツール紹介 自動投稿（Mac用）
#
# 毎日 21:00 に（11/30〜12/8は12・18・21時の1日3回、11/26〜29は21時だけ、それ以前は1日4回）、studio-next/intros.json の紹介から1つを選び、
# Safari で substack.com を開いて「紹介文＋画像＋スタジオネクストへのリンク」をノートに投稿します。
# 紹介×文言の組み合わせ（36通り）をランダムな順番で出し切るまで、同じ組み合わせは出しません（出し切ったら並べ直します）。
# Safari でログインしている状態をそのまま使うので、合言葉（Cookie）のコピーはいりません。
#
# 必要な設定（おはスタと同じ）:
#   Safari のメニュー「開発」→「Apple EventsからのJavaScriptを許可」にチェック
#
# Substack には公式の投稿APIがないため、ブラウザと同じ非公式の入り口を使います。
# Substack 側の変更で、ある日動かなくなる可能性があります。
#
# 使い方:
#   studio-next.sh          … 投稿する（12時台〜は「昼」、18時〜「夕方」、21時〜「夜」の分。同じ枠は1日1回だけ）
#   studio-next.sh check    … 投稿せず、Safari を操作できるかだけ確かめる
#   studio-next.sh force    … 時間や回数に関係なく、いま1回投稿する
#   studio-next.sh report   … 投稿せず、紹介ごとの文言といいね数の成績を表示する
#
# 文言とサムネの回し方（2026-11-30〜）:
#   intros.json の各紹介には文言が3つある（variants）。どれも文言ごとに別のサムネ付き
#   （variants[].image。studio-next/make_thumbs.py で作る）。
#     P・Q … 「こんなとき、困っていませんか？」＋困りごと1つ（明るい吹き出しのサムネ）
#     R    … 「こんなこと、ありませんか？」＋困りごと3つのチェック（紺のボードのサムネ）
#   12ツール×3＝36通りをランダムに並べて順に出す。出し切るまで同じ組み合わせは出ないので、
#   1日1回なら36日間、サムネも文言も毎回ちがう。同じツールは5投稿以内に出さない。
#   （〜2026-11-29は、前回のいいね数を見て文言を選び直していた）
#   2026-12-08〜 文言の最後に、困りごとにちなんだ問いかけ（💬 …）を付けて返信をもらいやすくした。
#   投稿の記録は $DIR/history.tsv（日付・紹介・文言・ノートID）に残り、report で成績を見られる。
# 設定のときは、$DIR/run-check や $DIR/run-force があれば、それぞれ check / force として動く（launchd 経由で確認するため）

set -u
export LANG=ja_JP.UTF-8

DIR="$HOME/Library/Application Support/studio-next"
LOG="$HOME/Library/Logs/studio-next.log"
INTROS_URL='https://raw.githubusercontent.com/karasui1014/ai-music-news/main/studio-next/intros.json'
MODE="${1:-post}"
if [ -f "$DIR/run-check" ]; then
  rm -f "$DIR/run-check"
  MODE=check
elif [ -f "$DIR/run-force" ]; then
  rm -f "$DIR/run-force"
  MODE=force
fi

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$LOG"; }
notify() { osascript -e "display notification \"$1\" with title \"スタジオネクスト自動投稿\"" >/dev/null 2>&1 || true; }
fail() { log "❌ $1"; notify "$1"; exit 1; }

# Safari で substack.com を開き、JavaScript を実行して、その結果（文字）を返す。
# JavaScript は window.__snext に結果を入れる。終わるまで最大90秒待つ。
run_in_safari() {
  osascript - "$1" <<'APPLESCRIPT' 2>&1
on run argv
  set js to item 1 of argv
  -- 開くページに目印をつけて、あとで「自分が開いたタブ」を確実に見分けられるようにする
  set marker to "studionext=" & ((random number from 100000 to 999999) as text)
  set targetURL to "https://substack.com/home?" & marker
  -- Safari が閉じていたら先に起動して、前回のウインドウが開き直されるのを待つ
  if not (application "Safari" is running) then
    tell application "Safari" to launch
    delay 10
  end if
  tell application "Safari"
    make new document with properties {URL:targetURL}
    -- 目印がついたタブを、すべてのウインドウから探す（最大20秒）
    set theTab to missing value
    repeat 20 times
      delay 1
      try
        repeat with wi from 1 to (count of windows)
          set winId to id of window wi
          repeat with ti from 1 to (count of tabs of window id winId)
            try
              if (URL of tab ti of window id winId) contains marker then
                set theTab to tab ti of window id winId
              end if
            end try
          end repeat
        end repeat
      end try
      if theTab is not missing value then exit repeat
    end repeat
    if theTab is missing value then
      return "ERROR Substack を開いたタブが見つかりませんでした"
    end if
    -- ページの読み込みを待つ（最大60秒）
    set loaded to false
    repeat 60 times
      delay 1
      try
        if (do JavaScript "document.readyState" in theTab) is "complete" then
          set loaded to true
          exit repeat
        end if
      on error errMsg
        if errMsg contains "JavaScript" then
          my closeIfSubstack(theTab)
          return "NEED_JS_SETTING " & errMsg
        end if
      end try
    end repeat
    if not loaded then
      my closeIfSubstack(theTab)
      return "ERROR substack.com を開けませんでした（ネットの状態を確認してください）"
    end if
    delay 2
    -- 本当に substack.com のページか確かめてから動かす（違ったら何もせず、タブも閉じない）
    set theHost to (do JavaScript "location.host" in theTab)
    if theHost is not "substack.com" then
      return "ERROR substack.com ではないページが開いていました: " & theHost
    end if
    do JavaScript js in theTab
    set resultText to "running"
    repeat 90 times
      delay 1
      set resultText to (do JavaScript "String(window.__snext)" in theTab)
      if resultText is not "running" then exit repeat
    end repeat
    my closeIfSubstack(theTab)
    return resultText
  end tell
end run

-- 自分が開いた substack.com のタブだけを閉じる（ほかのタブは絶対に閉じない）
on closeIfSubstack(theTab)
  tell application "Safari"
    try
      if (URL of theTab) starts with "https://substack.com/" then close theTab
    end try
  end tell
end closeIfSubstack
APPLESCRIPT
}

# Safari から返ってきた結果を見て、うまくいかなかったら止める
check_result() {
  case "$1" in
    OK*) ;;
    NEED_JS_SETTING*) fail 'Safari の「開発」→「Apple EventsからのJavaScriptを許可」にチェックを入れてください。' ;;
    *1743*|*"not allowed"*|*"許可されていません"*) fail 'Safari を操作する許可がありません。システム設定 → プライバシーとセキュリティ → オートメーション で許可してください。' ;;
    *LOGIN*) fail 'Safari で Substack にログインしていないようです。Safari で substack.com にログインしてください。' ;;
    *) fail "うまくいきませんでした: $(printf '%s' "$1" | head -c 300)" ;;
  esac
}

mkdir -p "$DIR"

# いいね数を取ってきて、次に使う文言を決める補助プログラム（Mac 標準の python3 で動く）
cat > "$DIR/variant.py" <<'PY'
import datetime, json, os, statistics, sys, urllib.request

UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/18.0 Safari/605.1.15")
HANDLE = "karasui"
_cache = {}

def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.load(r)

def score(nid):
    """いいね＋リステックの数。取れなかったら None"""
    if not nid:
        return None
    if nid in _cache:
        return _cache[nid]
    try:
        d = get("https://substack.com/api/v1/reader/comment/%s" % nid)
        c = (d.get("item") or {}).get("comment") or d.get("comment") or d
        v = int(c.get("reaction_count") or 0) + int(c.get("restacks") or 0)
    except Exception:
        v = None
    _cache[nid] = v
    return v

def load_hist(d):
    rows = []
    p = os.path.join(d, "history.tsv")
    if os.path.exists(p):
        for line in open(p, encoding="utf-8"):
            f = line.rstrip("\n").split("\t")
            if len(f) >= 4:
                rows.append({"date": f[0], "id": f[1], "var": f[2], "nid": f[3]})
    return rows

def load_items(d):
    return json.load(open(os.path.join(d, "intros.json"), encoding="utf-8"))

def keys_of(item):
    return [v["key"] for v in (item.get("variants") or [])] or ["A"]

def fmt(x):
    return ("%.1f" % x).rstrip("0").rstrip(".")

def choose(d, iid):
    item = next((i for i in load_items(d) if i.get("id") == iid), {})
    keys = keys_of(item)
    hist = load_hist(d)
    mine = [h for h in hist if h["id"] == iid and h["var"] in keys]
    if not mine:
        return keys[0], "はじめての紹介"
    last = mine[-1]
    ls = score(last["nid"])
    if ls is None:
        return last["var"], "前回の反応を取れなかったので同じ文言"
    recent = [s for s in (score(h["nid"]) for h in hist[-12:]) if s is not None]
    med = statistics.median(recent) if recent else 0
    if ls >= 1 and ls >= med:
        return last["var"], "前回%dいいねで好評（直近の中央値%s）なので同じ文言" % (ls, fmt(med))
    tried = []
    for h in mine:
        if h["var"] not in tried:
            tried.append(h["var"])
    untried = [k for k in keys if k not in tried]
    if untried:
        return untried[0], "前回%dいいね（直近の中央値%s）だったので、まだ試していない文言へ" % (ls, fmt(med))
    avg = {}
    for k in keys:
        ss = [s for s in (score(h["nid"]) for h in mine if h["var"] == k) if s is not None]
        avg[k] = sum(ss) / len(ss) if ss else 0
    li = keys.index(last["var"])
    cands = [k for k in keys if k != last["var"]] or keys
    best = max(cands, key=lambda k: (avg[k], -((keys.index(k) - li) % len(keys))))
    return best, "前回%dいいね。全部の文言を試したので、平均がいちばん良い文言へ" % ls

def latest_note_id():
    """数分以内に投稿された自分のノートのID（投稿の返事にIDが無かったときの予備）"""
    uid = get("https://substack.com/api/v1/user/%s/public_profile" % HANDLE)["id"]
    feed = get("https://substack.com/api/v1/reader/feed/profile/%s?types%%5B%%5D=note" % uid)
    c = feed["items"][0]["comment"]
    t = datetime.datetime.fromisoformat(c["date"].replace("Z", "+00:00"))
    if (datetime.datetime.now(datetime.timezone.utc) - t).total_seconds() < 900:
        return str(c["id"])
    return ""

def combos(d):
    """紹介×文言の組み合わせ（01:P のような形）をすべて返す"""
    return ["%s:%s" % (i["id"], k) for i in load_items(d) for k in keys_of(i)]

def shuffle(d):
    """組み合わせを全部並べる。12投稿をひと回りとして、ひと回りの中に各ツールが1回ずつ出る
    （1週間＝21投稿で、どのツールも1〜2回ずつ出る）。各ツールの文言は回ごとに別のものになる。
    ・同じツールは5投稿以内に続けない（1日3回なので、同じ日に同じツールが出ない）
    ・同じ文言の形（P/Q/R）は2回続けない（見た目が続かないように）
    ・並べ直した直後も、最近出たツールから始めない"""
    import random
    items = load_items(d)
    ids = [i["id"] for i in items]
    keys = {i["id"]: keys_of(i) for i in items}
    rounds = max(len(k) for k in keys.values())
    recent = [h["id"] for h in load_hist(d)[-5:]]
    for _ in range(5000):
        order = {i: random.sample(keys[i], len(keys[i])) for i in ids}
        out = []
        good = True
        for r in range(rounds):
            todo = [i for i in ids if r < len(order[i])]
            random.shuffle(todo)
            while todo:
                tail = (recent + [c.split(":")[0] for c in out])[-5:]
                last_key = out[-1].split(":")[1] if out else ""
                ok = [i for i in todo if i not in tail and order[i][r] != last_key]
                if not ok:
                    good = False
                    break
                i = ok[0]
                out.append("%s:%s" % (i, order[i][r]))
                todo.remove(i)
            if not good:
                break
        if good:
            return out
    all_c = combos(d)
    random.shuffle(all_c)
    return all_c

def report(d):
    hist = load_hist(d)
    print("紹介ごとの成績（いいね＋リステック）")
    for item in load_items(d):
        mine = [h for h in hist if h["id"] == item["id"]]
        line = "  %s %s" % (item["id"], item.get("title", ""))
        if not mine:
            print(line + " ： まだ投稿していません")
            continue
        parts = []
        for h in mine:
            s = score(h["nid"])
            parts.append("%s 文言%s ❤%s" % (h["date"][5:], h["var"], "?" if s is None else s))
        print(line + " ： " + " ／ ".join(parts))

if __name__ == "__main__":
    mode, d = sys.argv[1], sys.argv[2]
    if mode == "choose":
        k, why = choose(d, sys.argv[3])
        print(k + "\t" + why)
    elif mode == "combos":
        print("\n".join(combos(d)))
    elif mode == "shuffle":
        print("\n".join(shuffle(d)))
    elif mode == "latest":
        print(latest_note_id())
    elif mode == "report":
        report(d)
PY

if [ "$MODE" = report ]; then
  /usr/bin/python3 "$DIR/variant.py" report "$DIR"
  exit 0
fi

today=$(date +%Y-%m-%d)
hour=$((10#$(date +%H)))

# どの枠（昼／夕方／夜）の投稿かを決める（2026-11-30〜 12時・18時・21時の1日3回）
slot=manual
slot_ja=手動
if [ "$MODE" = post ]; then
  if [ "$hour" -ge 21 ]; then
    slot=night; slot_ja=夜
  elif [ "$hour" -ge 18 ]; then
    slot=evening; slot_ja=夕方
  elif [ "$hour" -ge 12 ]; then
    slot=noon; slot_ja=昼
  else
    # 夜中や朝に Mac が起きて、前の日の予約が遅れて動いたときは投稿しない
    log "投稿の時間（12時〜）ではないので、何もしません。"
    exit 0
  fi
  if [ "$(cat "$DIR/last-$slot" 2>/dev/null)" = "$today" ]; then
    log "今日の${slot_ja}の分はもう投稿済みなので、何もしません。"
    exit 0
  fi
fi

# スリープから起きた直後はネットがつながっていないことがあるので、最大3分待つ
for _ in $(seq 1 36); do
  curl -s -o /dev/null --max-time 5 https://substack.com && break
  sleep 5
done

if [ "$MODE" = check ]; then
  res=$(run_in_safari 'window.__snext = "OK"')
  check_result "$res"
  log '✅ Safari を操作できました（投稿はしていません）。'
  exit 0
fi

# 紹介のリストを GitHub から取ってくる（取れなかったら前回の分を使う）
if curl -fsS --max-time 20 "$INTROS_URL" -o "$DIR/intros.json.new"; then
  mv "$DIR/intros.json.new" "$DIR/intros.json"
else
  rm -f "$DIR/intros.json.new"
  log '⚠️ 紹介のリストを取れなかったので、前回の分を使います。'
fi
[ -f "$DIR/intros.json" ] || fail '紹介のリストがありません。'

# 順番待ちの列（queue）には「紹介:文言」（01:P など）の組み合わせが並ぶ（2026-11-30〜）。
# 全部の組み合わせ（12ツール×3＝36）を出し切るまで同じものは出ないので、
# 1日3回でも12日間は、サムネと文言が毎回ちがう。
all_combos=$(/usr/bin/python3 "$DIR/variant.py" combos "$DIR" 2>/dev/null || true)
[ -n "$all_combos" ] || fail 'intros.json に紹介が1つもありません。'

# 今もリストにある組み合わせだけを残す（前の形の「11」のような行は消える）
QUEUE="$DIR/queue"
touch "$QUEUE"
printf '%s\n' "$all_combos" > "$DIR/all-ids"
grep -xF -f "$DIR/all-ids" "$QUEUE" > "$QUEUE.tmp" || true
mv "$QUEUE.tmp" "$QUEUE"

# 列が空になったら、全部を並べ直す（同じツールが同じ日に出ないように）
if [ ! -s "$QUEUE" ]; then
  /usr/bin/python3 "$DIR/variant.py" shuffle "$DIR" > "$QUEUE.tmp" && mv "$QUEUE.tmp" "$QUEUE"
  [ -s "$QUEUE" ] || printf '%s\n' "$all_combos" > "$QUEUE"
  log "🔀 紹介の順番を並べ直しました: $(tr '\n' ' ' < "$QUEUE")"
fi

entry=$(head -n 1 "$QUEUE")
id=${entry%%:*}
variant=${entry#*:}
# 変数の直後に全角文字が来るときは必ず ${ } で囲む。
# Mac の古い bash（3.2）は「$id（」の「（」の一部まで変数名として読んでしまい、
# set -u のせいで「unbound variable」で黙って止まる（2026-10-11 に実際に起きた）
log "🧰 今回の紹介: ${id}・文言${variant}（${slot_ja}）"

# Safari の中で動かす JavaScript。
# 1) 紹介文と画像を GitHub から読む → 2) 画像を Substack に上げる → 3) 紹介文＋画像＋リンクでノートを投稿
#    画像だけうまくいかなかったときは、スタジオネクストのリンクのカードを付けて投稿する
# （Mac の古い bash は $( ) の中のヒアドキュメントを読み間違えることがあるので read で受け取る）
read -r -d '' js <<EOF || true
(function () {
  window.__snext = "running";
  var BASE = "https://raw.githubusercontent.com/karasui1014/ai-music-news/main/studio-next/";
  var SITE = "https://karasui1014.github.io/studio-next/";
  var ID = "$id";
  var VARIANT = "$variant";
  var note = "";
  var item = null;
  var post = function (path, body) {
    return fetch(path, {
      method: "POST", credentials: "include",
      headers: { "Content-Type": "application/json", "Accept": "application/json" },
      body: JSON.stringify(body)
    }).then(function (r) {
      return r.text().then(function (t) {
        if (r.status === 401 || r.status === 403) throw new Error("LOGIN " + r.status);
        if (r.status >= 300) throw new Error(path + " " + r.status + " " + t.slice(0, 200));
        return t ? JSON.parse(t) : {};
      });
    });
  };
  var toDataURL = function (blob) {
    return new Promise(function (resolve, reject) {
      var fr = new FileReader();
      fr.onload = function () { resolve(fr.result); };
      fr.onerror = function () { reject(new Error("画像を読めませんでした")); };
      fr.readAsDataURL(blob);
    });
  };
  var paragraph = function (line) {
    if (line === "") return { type: "paragraph" };
    var text = { type: "text", text: line };
    if (line === SITE) text.marks = [{ type: "link", attrs: { href: SITE } }];
    return { type: "paragraph", content: [text] };
  };
  fetch(BASE + "intros.json?t=" + Date.now())
    .then(function (r) { if (!r.ok) throw new Error("intros.json " + r.status); return r.json(); })
    .then(function (list) {
      for (var i = 0; i < list.length; i++) if (list[i].id === ID) item = list[i];
      if (!item) throw new Error("紹介 " + ID + " が見つかりませんでした");
      // 文言ごとにサムネがあればそれを使う（困りごとの文言とサムネをそろえるため。2026-11-30〜）
      var image = item.image;
      (item.variants || []).forEach(function (v) { if (v.key === VARIANT && v.image) image = v.image; });
      return fetch(BASE + image)
        .then(function (r) { if (!r.ok) throw new Error("画像 " + r.status); return r.blob(); })
        .then(toDataURL)
        .then(function (dataUrl) { return post("/api/v1/image", { image: dataUrl }); })
        .then(function (img) {
          if (!img.url) throw new Error("画像のURLがもらえませんでした");
          return post("/api/v1/comment/attachment", { url: img.url, type: "image" });
        })
        .then(function (att) {
          if (att.id === undefined) throw new Error("画像のカードを作れませんでした");
          return att.id;
        })
        .catch(function (e) {
          if (String(e.message).indexOf("LOGIN") === 0) throw e;
          note = " (画像なしでリンクのカードを付けました: " + String(e.message).slice(0, 120) + ")";
          return post("/api/v1/comment/attachment", { url: SITE, type: "link" })
            .then(function (att) { return att.id; })
            .catch(function () { return null; });
        });
    })
    .then(function (attId) {
      var chosen = item.lines;
      (item.variants || []).forEach(function (v) { if (v.key === VARIANT) chosen = v.lines; });
      var lines = chosen.concat(["", "▼ スタジオネクストはこちら", SITE]);
      var body = {
        bodyJson: { type: "doc", attrs: { schemaVersion: "v1" }, content: lines.map(paragraph) },
        tabId: "for-you", surface: "feed", replyMinimumRole: "everyone"
      };
      if (attId !== null && attId !== undefined) body.attachmentIds = [attId];
      return post("/api/v1/comment/feed", body);
    })
    .then(function (r) {
      var nid = (r && (r.id || (r.comment && r.comment.id))) || "";
      window.__snext = "OK id=" + nid + note;
    })
    .catch(function (e) { window.__snext = "ERROR " + e.message; });
})();
EOF

res=$(run_in_safari "$js")
check_result "$res"

# 投稿できたら、列の先頭を消して記録する
tail -n +2 "$QUEUE" > "$QUEUE.tmp" && mv "$QUEUE.tmp" "$QUEUE"
echo "$id" > "$DIR/last-id"
[ "$slot" = manual ] || echo "$today" > "$DIR/last-$slot"
warn=$(printf '%s' "$res" | sed -nE 's/^OK id=[0-9]* ?\((.*)\)$/\1/p')
[ -z "$warn" ] || log "⚠️ ${warn}"

# いいね数をあとで見るために、ノートのIDを記録する
nid=$(printf '%s' "$res" | sed -nE 's/^OK id=([0-9]+).*/\1/p')
if [ -z "$nid" ]; then
  sleep 5
  nid=$(/usr/bin/python3 "$DIR/variant.py" latest "$DIR" 2>/dev/null || true)
fi
printf '%s\t%s\t%s\t%s\n' "$today" "$id" "$variant" "$nid" >> "$DIR/history.tsv"
[ -n "$nid" ] || log "⚠️ ノートのIDが取れなかったので、今回の文言の成績は数えられません。"
log "✅ 投稿しました！（紹介 ${id}・文言${variant}）"
notify "ツール紹介を投稿しました🧰"
