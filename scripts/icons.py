"""icons.py <Icon.dc.html> <icons.js>: turns the canvas's Icon component into shell/kit/icons.js."""
import re, sys, json
from html.parser import HTMLParser
src, out = sys.argv[1], sys.argv[2]
s = open(src).read()
icons = {}
for name, head, inner in re.findall(r'<sc-if value="\{\{is\.(\w+)\}\}"[^>]*><svg ([^>]*)>(.*?)</svg></sc-if>', s, re.S):
    sw = float(re.search(r'stroke-width="([\d.]+)"', head).group(1))
    els = []
    class P(HTMLParser):
        def handle_starttag(self, tag, a):
            a = dict(a)
            known = {'d','cx','cy','r','x','y','width','height','rx','fill','stroke','opacity','stroke-width'}
            assert set(a) <= known, (name, tag, set(a) - known)
            f = a.get('fill') == 'currentColor'
            st = a.get('stroke') != 'none'
            e = {'f': int(f), 's': int(st)}
            op = a.get('opacity')
            if 'stroke-width' in a: e['w'] = float(a['stroke-width'])
            if op: e['lv'] = {'{{a1}}': 1, '{{a2}}': 45, '{{a3}}': 80}[op]
            if tag == 'path': e['d'] = a['d']
            elif tag == 'circle':
                cx, cy, r = (float(a[k]) for k in ('cx','cy','r'))
                e['d'] = f'M{cx-r:g} {cy:g}a{r:g} {r:g} 0 1 0 {2*r:g} 0a{r:g} {r:g} 0 1 0 {-2*r:g} 0z'
            elif tag == 'rect':
                x, y, h = float(a['x']), float(a['y']), float(a['height'])
                rx = float(a.get('rx', 0))
                if a['width'] == '{{bw}}': e['rect'] = [x, y, h, rx]
                else: e['d'] = rect(x, y, float(a['width']), h, rx)
            els.append(e)
    def rect(x, y, w, h, r):
        if r == 0: return f'M{x:g} {y:g}h{w:g}v{h:g}h{-w:g}z'
        return (f'M{x+r:g} {y:g}h{w-2*r:g}a{r:g} {r:g} 0 0 1 {r:g} {r:g}v{h-2*r:g}a{r:g} {r:g} 0 0 1 {-r:g} {r:g}'
                f'h{-(w-2*r):g}a{r:g} {r:g} 0 0 1 {-r:g} {-r:g}v{-(h-2*r):g}a{r:g} {r:g} 0 0 1 {r:g} {-r:g}z')
    P().feed(inner)
    icons[name] = {'w': sw, 'els': els} if sw != 1.8 else {'els': els}
js = """.pragma library

// Generated from the canvas's Icon component (Icon.dc.html): 24 px stroke icons.
// Each element has a path d, f (filled) and s (stroked); lv is the level from which it is
// drawn at full opacity; w is a stroke width other than 1.8; rect is the battery's fill, whose width follows the level.
var set = %s;

function rect(x, y, w, h, r) {
    return "M" + (x + r) + " " + y + "h" + (w - 2 * r) + "a" + r + " " + r + " 0 0 1 " + r + " " + r
        + "v" + (h - 2 * r) + "a" + r + " " + r + " 0 0 1 " + (-r) + " " + r
        + "h" + (-(w - 2 * r)) + "a" + r + " " + r + " 0 0 1 " + (-r) + " " + (-r)
        + "v" + (-(h - 2 * r)) + "a" + r + " " + r + " 0 0 1 " + r + " " + (-r) + "z";
}

// The elements of icon `name` at `level` (0 to 100), ready to draw.
function elements(name, level) {
    var icon = set[name] || set.alert;
    var lv = Math.min(100, Math.max(0, level));
    return icon.els.map(function (e) {
        var w = Math.max(0.5, 13 * lv / 100);
        var d = e.rect ? rect(e.rect[0], e.rect[1], w, e.rect[2], Math.min(e.rect[3], w / 2)) : e.d;
        return { d: d, fill: !!e.f, stroke: !!e.s, width: e.w || icon.w || 1.8, opacity: e.lv === undefined || lv >= e.lv ? 1 : 0.28 };
    });
}
""" % json.dumps(icons, separators=(',', ':'))
open(out, 'w').write(js)
