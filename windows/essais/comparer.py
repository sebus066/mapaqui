#!/usr/bin/env python3
"""Compare ce que produisent deux moteurs de Mapaqui (Mac et Windows) à partir des mêmes données.

  comparer.py empreinte <dossier relief> <carte.img>   -> JSON (pour comparer à distance)
  comparer.py relief <dossier A> <dossier B>
  comparer.py styles <dossier A> <dossier B>
  comparer.py carte <A.img> <B.img>
L'ordre des courbes varie d'une fabrication à l'autre sur Mac : on compare donc des ensembles.
"""
import collections, hashlib, json, os, struct, sys, zlib


def varint(d, i):
    v = s = 0
    while True:
        o = d[i]; i += 1; v |= (o & 127) << s; s += 7
        if o < 128: return v, i


def champs(d):
    i = 0
    while i < len(d):
        k, i = varint(d, i)
        if k & 7 == 0: v, i = varint(d, i)
        else: n, i = varint(d, i); v = d[i:i + n]; i += n
        yield k >> 3, v


def nombres(d, signe=True):
    i, l = 0, []
    while i < len(d):
        v, i = varint(d, i); l.append((v >> 1) ^ -(v & 1) if signe else v)
    return l


def cumul(l):
    t, s = 0, []
    for x in l: t += x; s.append(t)
    return s


def courbes(f):
    """Courbes d'un fichier : altitude, genre et points (au dix-millionième de degré)."""
    d, i, noeuds, lignes = open(f, 'rb').read(), 0, {}, []
    while i < len(d):
        n = struct.unpack('>I', d[i:i + 4])[0]; t = dict(champs(d[i + 4:i + 4 + n])); i += 4 + n
        b = dict(champs(d[i:i + t[3]])); i += t[3]
        textes, brut = [], zlib.decompress(b[3])
        assert len(brut) == b[2]
        for k, v in champs(brut):
            if k == 1: textes = [x.decode() for _, x in champs(v)]
            for g, w in champs(v) if k == 2 else ():
                c = list(champs(w))
                if g == 2:
                    c = dict(c); noeuds.update(zip(cumul(nombres(c[1])), zip(cumul(nombres(c[8])), cumul(nombres(c[9])))))
                if g == 3:
                    c = dict(c); e = dict(zip((textes[x] for x in nombres(c[2], False)), (textes[x] for x in nombres(c[3], False))))
                    lignes.append((int(e['ele']), e['contour_ext'], tuple(noeuds[x] for x in cumul(nombres(c[8])))))
    return lignes


def normal(c):
    """Une boucle peut commencer n'importe où."""
    e, g, p = c
    if p[0] == p[-1]:
        q = p[:-1]; k = q.index(min(q)); p = q[k:] + q[:k + 1] if k else p
    return e, g, min(p, p[::-1])


def relief(d):
    return {f: collections.Counter(map(normal, courbes(os.path.join(d, f)))) for f in sorted(os.listdir(d)) if f.isdigit()}


def interieur(f):
    """Fichiers internes d'une carte Garmin : nom -> contenu."""
    d = open(f, 'rb').read()
    x = d[0]
    if x: d = bytes(o ^ x for o in d)
    bloc = 1 << (d[0x61] + d[0x62])
    debut = d[0x40] * 512; s = {}
    i = 0x400 if debut <= 0x400 else debut
    while d[i] in (0, 1):
        if d[i] == 1:
            nom = d[i + 1:i + 12].decode('latin1').strip(); taille = struct.unpack('<I', d[i + 12:i + 16])[0]
            bl = [b for b in struct.unpack('<240H', d[i + 0x20:i + 0x200]) if b != 0xffff]
            y = s.setdefault(nom, [0, b'']); y[0] = y[0] or taille
            y[1] += b''.join(d[b * bloc:(b + 1) * bloc] for b in bl)
        i += 512
    return {n: y[1][:y[0]] for n, y in s.items() if n.strip()}


def sans_date(c):
    """L'en-tête d'un fichier interne porte sa date de fabrication (7 octets à la position 14)."""
    return c[:14] + b'\0' * 7 + c[21:]


def empreinte_relief(d):
    r = relief(d)
    return {f: [sum(c.values()), hashlib.sha256(repr(sorted(c.items())).encode()).hexdigest()[:16]] for f, c in r.items()}


def main(a):
    if a[0] == 'empreinte':
        json.dump({'relief': empreinte_relief(a[1]), 'carte': {n: len(c) for n, c in sorted(interieur(a[2]).items())}, 'octets': os.path.getsize(a[2])}, sys.stdout, indent=1); return 0
    if a[0] == 'relief':
        x, y = relief(a[1]), relief(a[2]); ok = x.keys() == y.keys()
        for f in x:
            m, n = x[f], y.get(f, collections.Counter()); ec = sum(((m - n) + (n - m)).values()); ok &= ec == 0
            print(f"{f} : {sum(m.values())} et {sum(n.values())} courbes, {sum(len(c[2]) * k for c, k in m.items())} points, {ec} différentes")
        print('IDENTIQUE' if ok else 'DIFFÉRENT'); return not ok
    if a[0] == 'styles':
        def lire(d): return {os.path.relpath(os.path.join(r, f), d): open(os.path.join(r, f), 'rb').read() for r, _, l in os.walk(d) for f in l}
        x, y = lire(a[1]), lire(a[2]); diff = [f for f in x.keys() | y.keys() if x.get(f) != y.get(f)]
        print(len(x), 'et', len(y), 'fichiers,', len(diff), 'différents', diff[:8]); print('IDENTIQUE' if x and not diff else 'DIFFÉRENT'); return bool(diff) or not x
    if a[0] == 'carte':
        x, y = interieur(a[1]), interieur(a[2]); pires = 0
        for n in sorted(x.keys() | y.keys()):
            p, q = sans_date(x.get(n, b'')), sans_date(y.get(n, b''))
            e = sum(i != j for i, j in zip(p, q)) + abs(len(p) - len(q)); pires += p != q
            print(f"{n:14} {len(p):9} {len(q):9}  " + ('identique' if p == q else f'{e} octets différents'))
        print(f"{len(x)} fichiers internes, {pires} différents ; tailles {os.path.getsize(a[1])} et {os.path.getsize(a[2])}"); return 0


sys.exit(main(sys.argv[1:]))
