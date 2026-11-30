# ツール紹介の「困りごと」サムネを作る（2026-11-30〜）
#
#   python3 studio-next/make_thumbs.py            … 全部作る
#   python3 studio-next/make_thumbs.py 01-P 10-Q  … 指定した分だけ作る
#
# intros.json の各文言（variants）にある thumb（pain=困りごと / fix=解決 / badge=プラン）を読んで、
# 元のサムネ（images/01.jpg など）の左側の女の子をそのまま使い、右側を
#   「こんなとき、困ってない？」→ 困りごとの吹き出し → ツール名 → 解決
# の並びに描き直して images/01-P.jpg のように保存する。
# 文字は画像生成AIに描かせず、ここで Mac のヒラギノで描く（字の崩れが出ないように）。
import json, os, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
FONT_DIR = "/System/Library/Fonts/"
W, H = 1600, 893
CUT = 600          # 元の絵の、ここより左（女の子）を使う
FADE = 140         # CUT の手前をこの幅でなじませる
LEFT = 640         # 右側の文字を置きはじめる位置
RIGHT = 1560

INK = (52, 48, 46)
TEAL = (44, 88, 102)
YELLOW = (246, 214, 140)
ORANGE = (226, 140, 60)
BADGE = {
    "Studio Premium": (214, 120, 60),
    "Studio Master": (199, 112, 106),
    "Studio Creator": (88, 136, 104),
    "無料": (70, 130, 150),
}


def font(weight, size):
    return ImageFont.truetype(FONT_DIR + "ヒラギノ角ゴシック W%d.ttc" % weight, size)


def fit(draw, text, weight, size, max_w):
    """幅に収まるまで文字を小さくする"""
    while size > 20:
        f = font(weight, size)
        if draw.textlength(text, font=f) <= max_w:
            return f
        size -= 2
    return font(weight, size)


def make(item, v, out):
    t = v["thumb"]
    src = Image.open(os.path.join(HERE, item["image"])).convert("RGB").resize((W, H))
    bg = src.getpixel((W - 20, 20))
    img = Image.new("RGB", (W, H), bg)
    # 左の女の子を、右端をぼかしながら貼る
    mask = Image.new("L", (W, H), 0)
    md = ImageDraw.Draw(mask)
    for x in range(CUT):
        a = 255 if x < CUT - FADE else int(255 * (CUT - x) / FADE)
        md.line([(x, 0), (x, H)], fill=a)
    img.paste(src, (0, 0), mask)
    d = ImageDraw.Draw(img)
    cx = (LEFT + RIGHT) // 2
    if t.get("style") == "check":
        draw_check(img, d, item, t, cx)
        img.save(out, quality=88)
        return

    # 1) こんなとき、困ってない？
    f = font(8, 46)
    label = "こんなとき、困ってない？"
    tw = d.textlength(label, font=f)
    d.rounded_rectangle([cx - tw / 2 - 34, 46, cx + tw / 2 + 34, 122], radius=38, fill=INK)
    d.text((cx, 84), label, font=f, fill="white", anchor="mm")

    # 2) 困りごとの吹き出し（女の子のほうへしっぽ）
    lines = t["pain"].split("\n")
    pf = None
    for ln in lines:
        g = fit(d, ln, 6, 62, RIGHT - LEFT - 110)
        pf = g if pf is None or g.size < pf.size else pf
    lh = int(pf.size * 1.38)
    top, bot = 160, 160 + 70 + lh * len(lines)
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([LEFT + 6, top + 10, RIGHT + 6, bot + 10], radius=44, fill=(0, 0, 0, 40))
    shadow = shadow.filter(ImageFilter.GaussianBlur(10))
    img.paste(shadow, (0, 0), shadow)
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([LEFT, top, RIGHT, bot], radius=44, fill="white", outline=(225, 215, 200), width=3)
    ty = (top + bot) // 2
    d.polygon([(LEFT + 2, ty - 26), (LEFT + 2, ty + 26), (LEFT - 40, ty + 44)], fill="white")
    d.line([(LEFT, ty + 26), (LEFT - 40, ty + 44), (LEFT, ty - 26)], fill=(225, 215, 200), width=3)
    y0 = (top + bot) / 2 - lh * (len(lines) - 1) / 2
    for i, ln in enumerate(lines):
        d.text((cx, y0 + i * lh), ln, font=pf, fill=INK, anchor="mm")

    # 3) 下向きの矢印
    ay = bot + 26
    d.polygon([(cx - 46, ay), (cx + 46, ay), (cx, ay + 46)], fill=ORANGE)

    # 4) ツール名（黄色の下線つき）と、解決
    tool = item["title"]
    tf = fit(d, tool, 8, 84, RIGHT - LEFT - 40)
    tyy = ay + 46 + 30 + tf.size // 2
    tw = d.textlength(tool, font=tf)
    d.rounded_rectangle([cx - tw / 2 - 14, tyy + tf.size * 0.12, cx + tw / 2 + 14, tyy + tf.size * 0.52], radius=14, fill=YELLOW)
    d.text((cx, tyy), tool, font=tf, fill=INK, anchor="mm")

    fx = t["fix"]
    ff = fit(d, fx, 8, 64, RIGHT - LEFT - 40)
    fy = tyy + tf.size // 2 + 34 + ff.size // 2
    fw = d.textlength(fx, font=ff)
    d.rounded_rectangle([cx - fw / 2 - 14, fy + ff.size * 0.12, cx + fw / 2 + 14, fy + ff.size * 0.52], radius=12, fill=YELLOW)
    d.text((cx, fy), fx, font=ff, fill=TEAL, anchor="mm")

    # 5) プランのバッジ（右下）
    b = t["badge"]
    bf = font(6, 38)
    bw = d.textlength(b, font=bf)
    bx1, by1 = RIGHT, H - 40
    d.rounded_rectangle([bx1 - bw - 64, by1 - 70, bx1, by1], radius=35, fill=BADGE.get(b, TEAL))
    d.text((bx1 - (bw + 64) / 2, by1 - 35), b, font=bf, fill="white", anchor="mm")

    img.save(out, quality=88)


NAVY = (36, 48, 66)


def draw_check(img, d, item, t, cx):
    """文言R用：紺のボードに「こんなこと、ありませんか？」と3つのチェック（2026-11-30〜）"""
    top, bot = 40, H - 40
    d.rounded_rectangle([LEFT - 10, top, RIGHT, bot], radius=40, fill=NAVY)
    # 見出し
    hf = font(8, 50)
    head = "こんなこと、ありませんか？"
    d.text((cx, top + 70), head, font=hf, fill="white", anchor="mm")
    hw = d.textlength(head, font=hf)
    d.line([(cx - hw / 2, top + 112), (cx + hw / 2, top + 112)], fill=YELLOW, width=4)
    # チェック3つ
    rows = t["pains"]
    rf = None
    for r in rows:
        g = fit(d, r, 6, 50, RIGHT - LEFT - 170)
        rf = g if rf is None or g.size < rf.size else rf
    x0, y = LEFT + 50, top + 190
    for r in rows:
        bx = x0
        d.rounded_rectangle([bx, y - 26, bx + 52, y + 26], radius=10, outline=YELLOW, width=5)
        d.line([(bx + 11, y), (bx + 23, y + 13), (bx + 44, y - 16)], fill=YELLOW, width=8, joint="curve")
        d.text((bx + 80, y), r, font=rf, fill="white", anchor="lm")
        y += 92
    # 区切り
    y += 6
    d.line([(LEFT + 50, y), (RIGHT - 60, y)], fill=(90, 104, 124), width=2)
    # ツール名（黄色）と解決（白）
    tool = item["title"]
    tf = fit(d, tool, 8, 74, RIGHT - LEFT - 100)
    ty = y + 30 + tf.size // 2
    d.text((cx, ty), tool, font=tf, fill=YELLOW, anchor="mm")
    ff = fit(d, t["fix"], 6, 50, RIGHT - LEFT - 100)
    fy = ty + tf.size // 2 + 24 + ff.size // 2
    d.text((cx, fy), t["fix"], font=ff, fill="white", anchor="mm")
    # プランのバッジ
    b = t["badge"]
    bf = font(6, 34)
    bw = d.textlength(b, font=bf)
    bx1, by1 = RIGHT - 30, bot - 28
    d.rounded_rectangle([bx1 - bw - 56, by1 - 62, bx1, by1], radius=31, fill=BADGE.get(b, TEAL))
    d.text((bx1 - (bw + 56) / 2, by1 - 31), b, font=bf, fill="white", anchor="mm")


def main(only):
    items = json.load(open(os.path.join(HERE, "intros.json"), encoding="utf-8"))
    for it in items:
        for v in it.get("variants", []):
            if "thumb" not in v or not v.get("image"):
                continue
            name = "%s-%s" % (it["id"], v["key"])
            if only and name not in only:
                continue
            out = os.path.join(HERE, v["image"])
            make(it, v, out)
            print("作りました:", out)


if __name__ == "__main__":
    main(sys.argv[1:])
