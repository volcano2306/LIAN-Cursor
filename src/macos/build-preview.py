"""Write a self-contained browser preview from the Mac application's actual cape."""

import argparse
import base64
import math
import plistlib
import struct
from pathlib import Path


ROLES = (
    ("arrow", "正常选择", "com.apple.coregraphics.Arrow"),
    ("busy", "后台运行", "com.apple.cursor.4"),
    ("wait", "等待", "com.apple.coregraphics.Wait"),
    ("text", "文本选择", "com.apple.coregraphics.IBeam"),
    ("link", "链接选择", "com.apple.cursor.13"),
    ("help", "帮助选择", "com.apple.cursor.40"),
    ("crosshair", "精确选择", "com.apple.cursor.7"),
    ("no", "不可用", "com.apple.cursor.3"),
    ("grab", "张手", "com.apple.cursor.12"),
    ("grabbing", "抓取", "com.apple.cursor.11"),
    ("horizontal", "水平调整", "com.apple.cursor.19"),
    ("vertical", "垂直调整", "com.apple.cursor.23"),
    ("nwse", "西北—东南调整", "com.apple.cursor.34"),
    ("nesw", "东北—西南调整", "com.apple.cursor.30"),
    ("move", "移动", "com.apple.coregraphics.Move"),
)


def image_url(png, width, height):
    if (png[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
            or struct.unpack(">II", png[16:24]) != (width, height)):
        raise ValueError("The cape image does not match its frame and scale metadata")
    return '"data:image/png;base64,' + base64.b64encode(png).decode("ascii") + '"'


def render(cape):
    cards, rules = [], []
    for name, label, key in ROLES:
        role = cape["Cursors"][key]
        count = role["FrameCount"]
        seconds = role["FrameDuration"]
        width, height = role["PointsWide"], role["PointsHigh"]
        hot_x, hot_y = role["HotSpotX"], role["HotSpotY"]
        if not (1 <= count <= 24 and (count == 1 or seconds > 0) and width.is_integer()
                and height.is_integer() and 0 <= hot_x < width and 0 <= hot_y < height):
            raise ValueError(f"Invalid cursor geometry in {key}")
        standard, retina = role["Representations"]
        source = image_url(retina, 2*width, 2*height*count)
        rules.append(f".art-{name}{{--sheet:url({source});--frames:{count};--duration:{seconds*count:.9g}s;"
                     f"--width:{width:g}px;--height:{height:g}px}}")
        if name in ("grab", "grabbing"):
            url = image_url(standard, width, height)
            x, y = math.floor(hot_x + .5), math.floor(hot_y + .5)
            selector = ".grab-test" if name == "grab" else ".grab-test:active,.grab-test.held"
            rules.append(f"{selector}{{cursor:url({url}) {x} {y},{name}}}")
        sprite = f"sprite art-{name}" + (" motion" if count > 1 else "")
        cards.append(f'<figure class="tile" data-x="{hot_x:g}" data-y="{hot_y:g}">'
                     f'<span class="{sprite}" aria-hidden="true"></span><figcaption>{label}</figcaption></figure>')
    return PAGE.replace("/* CURSORS */", "\n".join(rules)).replace("<!-- ROLES -->", "\n".join(cards))


PAGE = '''<!doctype html>
<html lang="zh-CN"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>LIAN-Cursor · 光标预览</title>
<style>
:root{color-scheme:light dark;--page:#f5f4f1;--paper:#fffefa;--ink:#292927;--muted:#64625d;--line:#dedcd5;--tile:#f8f7f4;--accent:#353532}
@media(prefers-color-scheme:dark){:root{--page:#1d1d1c;--paper:#262624;--ink:#f5f4ef;--muted:#b7b6b0;--line:#46453f;--tile:#2f2f2c;--accent:#e7e6de}}
*{box-sizing:border-box}body{margin:0;background:var(--page);color:var(--ink);font:15px/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif}
main{max-width:980px;margin:auto;padding:clamp(24px,6vw,64px) clamp(14px,4vw,40px)}header{margin:0 0 22px}
.brand{font-size:12px;font-weight:650;letter-spacing:.11em;color:var(--muted)}h1{font-size:clamp(30px,5vw,40px);line-height:1.2;letter-spacing:-.035em;margin:5px 0 0}
.gallery{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));border:1px solid var(--line);border-radius:16px;overflow:hidden;gap:1px;background:var(--line)}
.tile{margin:0;background:var(--paper);display:grid;justify-items:center;align-content:center;gap:10px;min-height:105px}
figcaption{font-size:13px;white-space:nowrap}.sprite{display:block;position:relative;flex:none;width:var(--width);height:var(--height);overflow:hidden;pointer-events:none}
.sprite::before{content:"";position:absolute;inset:0 0 auto;height:calc(100% * var(--frames));background:var(--sheet) 0 0/100% 100% no-repeat}
.motion::before{animation:frames var(--duration) steps(var(--frames),end) infinite}@keyframes frames{to{transform:translateY(-100%)}}
@media(prefers-reduced-motion:reduce){.motion::before{animation:none}}
.tile.tracking{cursor:none}.follower{position:fixed;left:0;top:0;z-index:5;pointer-events:none}
.note{font-size:12px;color:var(--muted);margin:11px 2px 24px}
.grab-test{appearance:none;display:flex;align-items:center;gap:15px;width:100%;padding:12px 20px;border:1px solid var(--line);border-radius:13px;background:var(--paper);color:var(--ink);text-align:left;font:inherit}
.grab-test:focus-visible{outline:2px solid var(--accent);outline-offset:3px}.grab-test strong{font-size:15px;font-weight:600}.grab-test small{display:block;color:var(--muted);font-size:12px}
.grab-test .art-grabbing,.grab-test .release,.grab-test:active .art-grab,.grab-test.held .art-grab,.grab-test:active .press,.grab-test.held .press{display:none}
.grab-test:active,.grab-test.held{background:var(--tile)}.grab-test:active .art-grabbing,.grab-test.held .art-grabbing,.grab-test:active .release,.grab-test.held .release{display:block}
@media(max-width:640px){.gallery{grid-template-columns:repeat(3,minmax(0,1fr))}.tile{min-height:92px}}
@media(max-width:320px){.gallery{grid-template-columns:repeat(2,minmax(0,1fr))}}
/* CURSORS */
</style></head><body><main>
<header><span class="brand">LIAN-Cursor</span><h1>光标预览</h1></header>
<section class="gallery" aria-label="光标图案"><!-- ROLES --></section>
<p class="note">部分 macOS 场景会使用系统自带的等待指针。这里可以查看「后台运行」和「等待」的完整动效。</p>
<button type="button" class="grab-test" aria-label="试用抓手，按住鼠标、空格或回车抓取，松开还原" aria-pressed="false">
<span class="sprite art-grab" aria-hidden="true"></span><span class="sprite art-grabbing" aria-hidden="true"></span>
<span><strong>试用抓手</strong><small class="press">按住抓取</small><small class="release">松开还原</small></span></button>
</main><script>
const grab=document.querySelector('.grab-test');
function hold(value){grab.classList.toggle('held',value);grab.setAttribute('aria-pressed',String(value))}
grab.addEventListener('pointerdown',e=>{if(e.button!==0)return;grab.setPointerCapture(e.pointerId);hold(true)});
for(const type of ['pointerup','pointercancel','lostpointercapture','blur']) grab.addEventListener(type,()=>hold(false));
for(const type of ['keydown','keyup']) grab.addEventListener(type,e=>{if(e.key===' '||e.key==='Enter'){e.preventDefault();hold(type==='keydown')}});
let tile=null, follower=null;
function clear(){if(tile)tile.classList.remove('tracking');if(follower)follower.remove();tile=follower=null}
for(const cell of document.querySelectorAll('.tile')){
  cell.addEventListener('pointermove',e=>{
    if(e.pointerType!=='mouse'&&e.pointerType!=='pen')return;
    if(tile!==cell){clear();tile=cell;follower=cell.querySelector('.sprite').cloneNode(false);
      follower.classList.add('follower');document.body.append(follower);cell.classList.add('tracking')}
    follower.style.transform='translate('+(e.clientX-Number(cell.dataset.x))+'px,'+(e.clientY-Number(cell.dataset.y))+'px)';
  });
  cell.addEventListener('pointerleave',clear);
}
window.addEventListener('blur',()=>{clear();hold(false)});window.addEventListener('scroll',clear,{passive:true});
</script></body></html>
'''


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cape", type=Path)
    parser.add_argument("html", type=Path)
    args = parser.parse_args()
    with args.cape.open("rb") as source:
        args.html.write_text(render(plistlib.load(source)), encoding="utf-8")
