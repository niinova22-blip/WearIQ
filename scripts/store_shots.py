#!/usr/bin/env python3
"""Turns raw simulator screenshots into App Store marketing images.

Usage:
  store_shots.py <raw_dir> <out_dir> <headline.ttf> <text.ttf> [en|tr]

raw_dir holds the captures named after DemoMode screens (result.png, avatar.png, …).
Each image is 1320x2868 (6.9"): a light headline, a short line under it, the screen in
a phone frame rising from the bottom, and one or two "chips" that call out what the
screen shows. The look is the app's own: near-black, white text, dark glass.
Both fonts are Inter's variable file; the weights are picked here.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1320, 2868
BACKGROUND = (9, 10, 10)        # Theme.screenBackground
SAGE = (105, 135, 120)          # the faint green-grey glow
INK = (242, 243, 242)           # Theme.accentFill
SOFT = (154, 160, 157)
KICKER = (132, 168, 150)
HEADLINE_SIZE = 132
MAX_LINE = 1200

# (screen, kicker, headline, line, chips), per language. Lines of a
# headline or a sentence are separated by "|".
SLOTS = {
    "en": [
        ("body", "ACCURATE 3D BODY SCAN", "Every part of you,|scanned in 3D", "One 10-second turn measures chest, waist, hips,|shoulders, arms and legs. No tape.", ["10 body measurements", "Processed on-device"]),
        ("avatar", "3D TRY-ON", "See the fit|before it ships", "Your size on your own 3D twin: tight, ideal|or loose, zone by zone, like real fabric.", ["Tight · Ideal · Loose", "Top + bottom together"]),
        ("result", "SIZE ADVICE", "Know your size|before you buy", "Your size in any garment, checked against|your chest, waist, hips, arms and legs.", ["✓  Chest · Waist · Hips", "S or M? It tells you why"]),
        ("history", "EVERY GARMENT", "Tops, jeans, dresses,|coats: all of them", "Shirts, tees, knits, jackets, skirts, trousers:|every cut, every leg, every brand.", ["Slim · Regular · Oversize", "Skinny to wide leg"]),
        ("style", "LEARNS YOUR STYLE", "It learns how|you like to dress", "Show your favourite outfit once: WearIQ learns|your cut and colours, and sizes for them.", ["\"M fits, S for your style\"", "Your colour palette"]),
        ("scan", "ANY STORE", "Any link, any|size chart", "Paste a product link, scan a barcode|or snap a size chart.", ["Works with 100+ stores", "TR · EU · US sizes"]),
        ("memory", "SAFARI", "Your size, right|where you shop", "WearIQ reads clothing pages as you browse|and keeps them ready for you.", ["Saved from Safari"]),
        ("profile", "YOUR MEASUREMENTS", "Every measurement,|in your pocket", "Chest, waist, hips, inseam and more,|each with how sure it is.", ["Tape it once to calibrate"]),
        ("passport", "SIZE PASSPORT", "Every brand,|every size system", "Your size in each brand, in TR, EU or US|sizes, and jeans in waist and length.", ["TR · EU · US", "Jeans: W32 L32"]),
    ],
    "tr": [
        ("body", "HASSAS 3D VÜCUT TARAMA", "Tüm vücudun|3D olarak taranır", "10 saniyelik tek tur; göğüs, bel, kalça, omuz,|kol ve bacakları ölçer. Mezura yok.", ["10 vücut ölçüsü", "Cihazında işlenir"]),
        ("avatar", "3D DENEME", "Gelmeden önce|üstünde gör", "Bedenin kendi 3D ikizinde: dar, ideal ya da|bol; bölge bölge, gerçek kumaş gibi.", ["Dar · İdeal · Bol", "Alt + üst birlikte"]),
        ("result", "BEDEN ÖNERİSİ", "Almadan önce|bedenini bil", "Her kıyafette bedenin; göğüs, bel, kalça,|kol ve bacak ölçülerine göre kontrol edilir.", ["✓  Göğüs · Bel · Kalça", "S mi M mi? Nedenini söyler"]),
        ("history", "HER KIYAFET", "Üst, jean, elbise,|kaban: hepsi", "Gömlek, tişört, triko, ceket, etek, pantolon:|her kesim, her paça, her marka.", ["Dar · Normal · Oversize", "Dar paçadan bol paçaya"]),
        ("style", "TARZINI ÖĞRENİR", "Nasıl giyindiğini|öğrenir", "En sevdiğin kombini bir kez göster: kesimini|ve renklerini öğrenir, bedeni ona göre önerir.", ["\"M olur, tarzına S\"", "Renk paletin"]),
        ("scan", "HER MAĞAZA", "Her bağlantı,|her beden tablosu", "Ürün bağlantısını yapıştır, barkodu okut|ya da beden tablosunun fotoğrafını çek.", ["100+ mağazayla çalışır", "TR · EU · US bedenler"]),
        ("memory", "SAFARI", "Bedenin, alışveriş|yaptığın yerde", "WearIQ gezdiğin giyim sayfalarını okur|ve senin için hazır tutar.", ["Safari'den kaydedildi"]),
        ("profile", "ÖLÇÜLERİN", "Tüm ölçülerin|cebinde", "Göğüs, bel, kalça, iç bacak ve fazlası,|her biri güven aralığıyla.", ["Mezurayla bir kez ayarla"]),
        ("passport", "BEDEN PASAPORTU", "Her marka,|her beden sistemi", "Her markada bedenin; TR, EU ya da US|bedenle, jean'de bel ve boy ile.", ["TR · EU · US", "Jean: 32/32"]),
    ],
}


def glow(img, centre, radius, colour, alpha):
    # Transparent in the glow's own colour, so the blur's edge doesn't turn grey.
    layer = Image.new("RGBA", (W, H), colour + (0,))
    d = ImageDraw.Draw(layer)
    x, y = centre
    d.ellipse((x - radius, y - radius, x + radius, y + radius), fill=colour + (alpha,))
    layer = layer.filter(ImageFilter.GaussianBlur(radius // 2))
    img.alpha_composite(layer)


def rounded(img, radius):
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, img.size[0] - 1, img.size[1] - 1), radius, fill=255)
    out = Image.new("RGBA", img.size, (0, 0, 0, 0))
    out.paste(img, (0, 0), mask)
    return out


def phone(screen, width):
    """The screenshot in a slim graphite frame with the screen's own rounded corners."""
    bezel = int(width * 0.028)
    inner_w = width - 2 * bezel
    shot = screen.convert("RGBA").resize((inner_w, int(screen.height * inner_w / screen.width)), Image.LANCZOS)
    radius = int(inner_w * 0.13)
    frame = Image.new("RGBA", (width, shot.height + 2 * bezel), (0, 0, 0, 0))
    # The light edge keeps a near-black frame apart from the near-black page.
    ImageDraw.Draw(frame).rounded_rectangle((0, 0, frame.width - 1, frame.height - 1), radius + bezel,
                                            fill=(24, 26, 26, 255), outline=(70, 74, 72, 255), width=3)
    frame.alpha_composite(rounded(shot, radius), (bezel, bezel))
    return frame


def shadow(size, radius, alpha):
    s = Image.new("RGBA", (size[0] + 200, size[1] + 200), (0, 0, 0, 0))
    ImageDraw.Draw(s).rounded_rectangle((100, 100, 100 + size[0], 100 + size[1]), radius, fill=(0, 0, 0, alpha))
    return s.filter(ImageFilter.GaussianBlur(45))


def chip_size(text, font):
    box = font.getbbox(text)
    return box[2] - box[0] + 88, box[3] - box[1] + 52


def chip(img, text, font, x, y):
    """A dark glass capsule at (x, y): the page behind it, blurred and tinted."""
    w, h = chip_size(text, font)
    sh = Image.new("RGBA", (w + 60, h + 60), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle((30, 40, 30 + w, 40 + h), h // 2, fill=(0, 0, 0, 160))
    img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(14)), (x - 30, y - 30))
    glass = img.crop((x, y, x + w, y + h)).filter(ImageFilter.GaussianBlur(24))
    glass.alpha_composite(Image.new("RGBA", glass.size, (34, 38, 36, 215)))
    ImageDraw.Draw(glass).rounded_rectangle((0, 0, w - 1, h - 1), h // 2, outline=(255, 255, 255, 60), width=2)
    img.alpha_composite(rounded(glass, h // 2), (x, y))
    box = font.getbbox(text)
    ImageDraw.Draw(img).text((x + 44 - box[0], y + 26 - box[1]), text, font=font, fill=INK)


def fitted(font, lines):
    """The headline font, smaller if its widest line would pass MAX_LINE."""
    widest = max(font.getlength(line) for line in lines)
    if widest <= MAX_LINE:
        return font
    small = font.font_variant(size=int(font.size * MAX_LINE / widest))
    small.set_variation_by_name(b"Light")
    return small


def compose(raw, slot, fonts):
    name, kicker, headline, line, chips = slot
    img = Image.new("RGBA", (W, H), BACKGROUND + (255,))
    glow(img, (W - 140, 520), 420, SAGE, 55)
    glow(img, (120, H - 600), 520, SAGE, 45)
    d = ImageDraw.Draw(img)
    light, sans, sans_bold, chip_font = fonts
    y = 170
    spaced = " ".join(kicker)  # tracked-out caps
    d.text((W // 2, y), spaced, font=sans_bold, fill=KICKER, anchor="mt")
    y += 92
    lines = headline.split("|")
    title = fitted(light, lines)
    for text_line in lines:
        d.text((W // 2, y), text_line, font=title, fill=INK, anchor="mt")
        y += 146
    y += 22
    for text_line in line.split("|"):
        d.text((W // 2, y), text_line, font=sans, fill=SOFT, anchor="mt")
        y += 66
    # The phone rises from the bottom edge.
    top = y + 70
    width = 930
    frame = phone(raw, width)
    x = (W - width) // 2
    sh = shadow(frame.size, 120, 170)
    img.alpha_composite(sh, (x - 100, top - 70))
    img.alpha_composite(frame, (x, top))
    # On the phone's edges, clear of what the screen says: one over its top corner,
    # one above the floating tab bar.
    for i, text in enumerate(chips[:2]):
        w, _ = chip_size(text, chip_font)
        if i == 0:
            chip(img, text, chip_font, 70, top - 10)
        else:
            chip(img, text, chip_font, W - 70 - w, top + frame.height - 390)
    return img.convert("RGB")


def load(path, size, weight):
    # A missing weight fails here rather than quietly drawing the default one.
    font = ImageFont.truetype(path, size)
    font.set_variation_by_name(weight)
    return font


def main(raw_dir, out_dir, headline_path, text_path, lang="en"):
    os.makedirs(out_dir, exist_ok=True)
    fonts = (load(headline_path, HEADLINE_SIZE, b"Light"), load(text_path, 50, b"Regular"),
             load(text_path, 42, b"Bold"), load(text_path, 50, b"Medium"))
    n = 0
    for slot in SLOTS[lang]:
        path = os.path.join(raw_dir, slot[0] + ".png")
        if not os.path.exists(path):
            print("missing", path)
            continue
        n += 1
        compose(Image.open(path), slot, fonts).save(
            os.path.join(out_dir, f"{n:02d}_{slot[0]}.png"), optimize=True)
        print("made", slot[0])


if __name__ == "__main__":
    if len(sys.argv) not in (5, 6):
        sys.exit(__doc__)
    main(*sys.argv[1:])
