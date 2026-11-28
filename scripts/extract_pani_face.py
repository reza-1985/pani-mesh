import os
from collections import deque
from PIL import Image, ImageChops, ImageDraw, ImageFilter

LOGO_SRC = "images/pani-mesh-logo.png"
FALLBACK_SRC = "android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"
MIPMAPS = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}


def crop_outer_black_border(img: Image.Image, threshold: int = 20) -> Image.Image:
    rgba = img.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()
    mask = Image.new("L", (w, h), 0)
    mpx = mask.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a > 10 and (r > threshold or g > threshold or b > threshold):
                mpx[x, y] = 255
    bbox = mask.getbbox()
    return rgba.crop(bbox) if bbox else rgba


def make_circular_icon(icon: Image.Image) -> Image.Image:
    size = icon.width
    scale = 4
    big_mask = Image.new("L", (size * scale, size * scale), 0)
    ImageDraw.Draw(big_mask).ellipse(
        (0, 0, size * scale - 1, size * scale - 1), fill=255
    )
    circle_mask = big_mask.resize((size, size), Image.Resampling.LANCZOS)
    out = icon.copy()
    alpha = ImageChops.darker(out.getchannel("A"), circle_mask)
    out.putalpha(alpha)
    return out


def generate_icons_from_logo(logo: Image.Image) -> None:
    for density, size in MIPMAPS.items():
        out_dir = f"android/app/src/main/res/mipmap-{density}"
        os.makedirs(out_dir, exist_ok=True)
        icon = logo.resize((size, size), Image.Resampling.LANCZOS)
        icon.save(f"{out_dir}/ic_launcher.png", "PNG")
        make_circular_icon(icon).save(f"{out_dir}/ic_launcher_round.png", "PNG")

    os.makedirs("assets/icons", exist_ok=True)
    logo.resize((512, 512), Image.Resampling.LANCZOS).save(
        "assets/icons/pani_mesh_logo.png", "PNG"
    )


def extract_pani_face(img: Image.Image) -> None:
    w, h = img.size
    crop = img.crop((int(w * 0.20), int(h * 0.20), int(w * 0.80), int(h * 0.82)))
    cw, ch = crop.size
    px = crop.load()

    bg = [[False] * cw for _ in range(ch)]
    q = deque()

    def is_bg(r, g, b):
        if r > 165 and g > 145 and b > 110 and abs(r - g) < 55:
            return False
        if r < 95 and g < 105 and b < 150:
            return True
        if b > r + 20 or b > g + 20:
            return True
        if r > 120 and g < 115 and b < 115:
            return True
        return False

    for x in range(cw):
        for y in (0, ch - 1):
            if is_bg(*px[x, y][:3]):
                bg[y][x] = True
                q.append((x, y))
    for y in range(ch):
        for x in (0, cw - 1):
            if not bg[y][x] and is_bg(*px[x, y][:3]):
                bg[y][x] = True
                q.append((x, y))

    while q:
        x, y = q.popleft()
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < cw and 0 <= ny < ch and not bg[ny][nx] and is_bg(*px[nx, ny][:3]):
                bg[ny][nx] = True
                q.append((nx, ny))

    vis = [[False] * cw for _ in range(ch)]
    best = []
    for y in range(ch):
        for x in range(cw):
            if not bg[y][x] and not vis[y][x]:
                comp = []
                dq = deque([(x, y)])
                vis[y][x] = True
                while dq:
                    cx, cy = dq.popleft()
                    comp.append((cx, cy))
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        nx, ny = cx + dx, cy + dy
                        if 0 <= nx < cw and 0 <= ny < ch and not bg[ny][nx] and not vis[ny][nx]:
                            vis[ny][nx] = True
                            dq.append((nx, ny))
                if len(comp) > len(best):
                    best = comp

    mask = Image.new("L", (cw, ch), 0)
    mpx = mask.load()
    for x, y in best:
        mpx[x, y] = 255
    mask = mask.filter(ImageFilter.GaussianBlur(radius=0.8))
    crop.putalpha(mask)

    out = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
    r_img = crop.resize((220, int(220 * ch / cw)), Image.Resampling.LANCZOS)
    out.paste(r_img, ((256 - r_img.width) // 2, (256 - r_img.height) // 2), r_img)
    os.makedirs("assets/icons", exist_ok=True)
    out.save("assets/icons/pani_face_only.png", "PNG")


def main() -> None:
    if os.path.exists(LOGO_SRC):
        logo = crop_outer_black_border(Image.open(LOGO_SRC))
        generate_icons_from_logo(logo)
        extract_pani_face(logo)
    else:
        img = Image.open(FALLBACK_SRC).convert("RGBA")
        extract_pani_face(img)

main()

