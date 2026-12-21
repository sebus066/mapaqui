#!/usr/bin/env python3
"""Fausse montre Garmin en USB, pour essayer la vraie liaison MTP de Windows sans matériel.

  fausse_montre.py [journal]      puis, sous Windows : usbip.exe attach -r 127.0.0.1 -b 1-1

Le programme parle USB/IP (port 3240). Windows voit alors un appareil USB et lui attribue son propre pilote MTP,
celui qui sert aussi aux vraies montres. Le contenu est en mémoire : tout disparaît à l'arrêt.
"""
import socket, struct, sys, time

VID, PID = 0x091E, 0x50F0
MODELE = 'Forerunner 965'
STOCK = 0x00010001
RACINE = 0xFFFFFFFF
CAPACITE = 256 << 20
journal = open(sys.argv[1], 'w', encoding='utf8') if len(sys.argv) > 1 else sys.stdout
t0 = time.time()
def dire(*a): print(f'{time.time() - t0:8.3f}', *a, file=journal, flush=True)

u8, u16, u32, u64 = (lambda v, f=f: struct.pack('<' + f, v) for f in 'BHIQ')
def chaine(s): return u8(len(s) + 1) + (s + '\0').encode('utf-16le') if s else u8(0)
def liste(l, f=u16): return u32(len(l)) + b''.join(map(f, l))
def lire_chaine(d, i):
    n = d[i]; return d[i + 1:i + 1 + 2 * n].decode('utf-16le').rstrip('\0'), i + 1 + 2 * n


# --- Contenu : numéro -> [parent, nom, contenu ou None pour un dossier]
objets = {1: [0, 'GARMIN', None], 2: [0, 'Music', None]}
def ajouter(parent, nom, contenu):
    n = max(objets) + 1; objets[n] = [parent, nom, contenu]; return n
for f in ('gmapbmap.img', 'D1234567A.img', 'MapEssai.img'): ajouter(1, f, bytes(3000))
ajouter(1, 'GarminDevice.xml', b'<Device/>')
ajouter(ajouter(1, 'Courses', None), 'illisible.fit', bytes(40)); ajouter(1, 'NewFiles', None)
def libre(): return CAPACITE - sum(len(o[2]) for o in objets.values() if o[2] is not None)

OPS = [0x1001, 0x1002, 0x1003, 0x1004, 0x1005, 0x1006, 0x1007, 0x1008, 0x1009, 0x100B, 0x100C, 0x100D, 0x1014, 0x1015, 0x101B, 0x9801, 0x9802, 0x9803]
FORMATS = [0x3000, 0x3001]
DATE = '20261201T120000'
# Propriétés d'objet : numéro -> (type, valeur)
PROPS = {
    0xDC01: (6, lambda n, o: u32(STOCK)), 0xDC02: (4, lambda n, o: u16(0x3001 if o[2] is None else 0x3000)), 0xDC03: (4, lambda n, o: u16(0)),
    0xDC04: (8, lambda n, o: u64(len(o[2] or b''))), 0xDC07: (0xFFFF, lambda n, o: chaine(o[1])), 0xDC09: (0xFFFF, lambda n, o: chaine(DATE)),
    0xDC0B: (6, lambda n, o: u32(o[0])), 0xDC41: (10, lambda n, o: u64(n) + u64(0x965)), 0xDC44: (0xFFFF, lambda n, o: chaine(o[1])),
}
VIDE = {4: u16(0), 6: u32(0), 8: u64(0), 10: bytes(16), 0xFFFF: u8(0)}
OK, ERREUR, NON_GERE, OBJET, PARENT, PLEIN = 0x2001, 0x2002, 0x2005, 0x2009, 0x201A, 0x200C


class Mtp:
    def __init__(self): self.recu = bytearray(); self.sorties = []; self.attendu = None; self.envoi = None

    def annuler(self):
        dire('ANNULATION par Windows'); self.recu.clear(); self.sorties.clear(); self.attendu = None
        if self.envoi: objets.pop(self.envoi[0], None); self.envoi = None

    def entrer(self, d):
        self.recu += d
        while len(self.recu) >= 12:
            n, genre, code, tid = struct.unpack_from('<IHHI', self.recu)
            if len(self.recu) < n: return
            corps = bytes(self.recu[12:n]); del self.recu[:n]
            if genre == 1:
                p = list(struct.unpack(f'<{len(corps) // 4}I', corps))
                if code in (0x100C, 0x100D): self.attendu = (code, p)
                else: self.repondre(code, tid, *self.traiter(code, p))
            elif genre == 2 and self.attendu:
                (c, p), self.attendu = self.attendu, None
                self.repondre(c, tid, *self.recevoir(c, p, corps))

    def repondre(self, code, tid, etat, params=(), donnees=None):
        dire(f'opération {code:04x} -> {etat:04x} {[hex(x) for x in params]}' + (f' {len(donnees)} octets' if donnees is not None else ''))
        if donnees is not None: self.sortir(struct.pack('<IHHI', 12 + len(donnees), 2, code, tid) + donnees)
        self.sortir(struct.pack('<IHHI', 12 + 4 * len(params), 3, etat, tid) + b''.join(map(u32, params)))

    def sortir(self, d): self.sorties.append([memoryview(d), len(d) % 512 == 0])

    def lire(self, n):
        """Ce que rend une lecture de n octets, ou None s'il faut attendre."""
        if not self.sorties: return None
        s = self.sorties[0]; d = bytes(s[0][:n]); s[0] = s[0][n:]
        if len(d) < n or (not len(s[0]) and not s[1]): self.sorties.pop(0)
        return d

    def recevoir(self, code, p, d):
        if code == 0x100C:
            parent = struct.unpack_from('<I', d, 38)[0] if len(p) < 2 else p[1]
            parent = 0 if parent == RACINE else parent
            octets = struct.unpack_from('<I', d, 8)[0]; nom = lire_chaine(d, 52)[0]
            dire('nouvel objet', nom, octets, 'dans', parent)
            if parent and (parent not in objets or objets[parent][2] is not None): return PARENT,
            if octets > libre(): return PLEIN,
            if struct.unpack_from('<H', d, 4)[0] == 0x3001: n = ajouter(parent, nom, None)
            else: n = ajouter(parent, nom, b''); self.envoi = (n, octets)
            return OK, (STOCK, parent or RACINE, n)
        if not self.envoi: return 0x2015,
        (n, octets), self.envoi = self.envoi, None
        if len(d) != octets: objets.pop(n); return 0x2007,
        objets[n][2] = d; dire('reçu', objets[n][1], len(d)); return OK,

    def traiter(self, code, p):
        o = objets.get(p[0]) if p else None
        if code == 0x1001:
            return OK, (), u16(100) + u32(6) + u16(100) + chaine('microsoft.com: 1.0; ') + u16(0) + liste(OPS) + liste([]) + liste([0xD402]) + liste([]) + liste(FORMATS) \
                + chaine('Garmin') + chaine(MODELE) + chaine('1.00') + chaine('0000000000000965')
        if code in (0x1002, 0x1003): return OK,
        if code == 0x1004: return OK, (), liste([STOCK], u32)
        if code == 0x1005: return OK, (), u16(3) + u16(2) + u16(0) + u64(CAPACITE) + u64(libre()) + u32(0xFFFFFFFF) + chaine('Primary') + chaine('')
        if code in (0x1006, 0x1007):
            f, parent = (p + [0, 0])[1:3]
            l = [n for n, x in objets.items() if (parent == 0 or x[0] == (0 if parent == RACINE else parent)) and f in (0, 0xFFFFFFFF, 0x3001 if x[2] is None else 0x3000)]
            return (OK, (len(l),)) if code == 0x1006 else (OK, (), liste(l, u32))
        if code in (0x1014, 0x1015):
            if p[0] != 0xD402: return 0x200A,
            return OK, (), chaine(MODELE) if code == 0x1015 else u16(0xD402) + u16(0xFFFF) + u8(0) + chaine(MODELE) * 2 + u8(0)
        if code == 0x9801: return OK, (), liste(list(PROPS))
        if code == 0x9802:
            if p[0] not in PROPS: return 0xA801,
            t = PROPS[p[0]][0]; return OK, (), u16(p[0]) + u16(t) + u8(0) + VIDE[t] + u32(0) + u8(0)
        if code not in OPS: return NON_GERE,
        if not o: return OBJET,
        if code == 0x9803: return (OK, (), PROPS[p[1]][1](p[0], o)) if p[1] in PROPS else (0xA801,)
        if code == 0x1008:
            dossier = o[2] is None
            return OK, (), u32(STOCK) + u16(0x3001 if dossier else 0x3000) + u16(0) + u32(len(o[2] or b'')) + u16(0) + u32(0) * 6 + u32(o[0]) + u16(dossier) + u32(0) * 2 \
                + chaine(o[1]) + chaine(DATE) * 2 + chaine('')
        if code == 0x1009: return OK, (), o[2] or b''
        if code == 0x101B: d = (o[2] or b'')[p[1]:p[1] + p[2]]; return OK, (len(d),), d
        if code == 0x100B:
            dire('SUPPRESSION de', o[1])
            if any(x[0] == p[0] for x in objets.values()): return 0x2012,
            del objets[p[0]]; return OK,
        return ERREUR,


# --- USB : descripteurs
APPAREIL = struct.pack('<BBHBBBBHHHBBBB', 18, 1, 0x0200, 0, 0, 0, 64, VID, PID, 0x0100, 1, 2, 3, 1)
def point(n, attr, taille, inter): return struct.pack('<BBBBHB', 7, 5, n, attr, taille, inter)
INTERFACE = struct.pack('<BBBBBBBBB', 9, 4, 0, 0, 3, 6, 1, 1, 4) + point(0x81, 2, 512, 0) + point(0x02, 2, 512, 0) + point(0x83, 3, 64, 6)
CONFIG = struct.pack('<BBHBBBBB', 9, 2, 9 + len(INTERFACE), 1, 1, 0, 0x80, 250) + INTERFACE
TEXTES = {1: 'Garmin', 2: MODELE, 3: '0000000000000965', 4: 'MTP'}
MS_CODE = 0x21
MS_ID = struct.pack('<IHHB7x', 40, 0x0100, 4, 1) + struct.pack('<BB8s8s6x', 0, 1, b'MTP', b'')

def controle(m, prep, donnees):
    """Rend les octets à envoyer, ou None pour refuser."""
    genre, req, val, idx, n = struct.unpack('<BBHHH', prep)
    if genre & 0x60 == 0x40: return MS_ID[:n] if req == MS_CODE and idx == 4 else None
    if genre & 0x60 == 0x20:
        if req == 0x67: return (u16(4) + u16(OK))[:n]
        if req in (0x64, 0x66): m.annuler(); return b''
        return None
    if req == 6:
        t, i = val >> 8, val & 255
        if t == 1: return APPAREIL[:n]
        if t == 2: return CONFIG[:n]
        if t == 3 and i == 0: return b'\x04\x03\x09\x04'[:n]
        if t == 3 and i == 0xEE: return (b'\x12\x03' + 'MSFT100'.encode('utf-16le') + u8(MS_CODE) + b'\0')[:n]
        if t == 3 and i in TEXTES: s = TEXTES[i].encode('utf-16le'); return (u8(len(s) + 2) + b'\x03' + s)[:n]
        return None
    if req == 0: return b'\0\0'[:n]
    if req == 8: return b'\x01'
    if req == 10: return b'\0'
    return b'' if req in (1, 3, 5, 9, 11) else None


# --- USB/IP
FICHE = b'/fausse/montre'.ljust(256, b'\0') + b'1-1'.ljust(32, b'\0') + struct.pack('>IIIHHHBBBBBB', 1, 1, 3, VID, PID, 0x0100, 0, 0, 0, 1, 1, 1)

def tout(s, n):
    d = bytearray()
    while len(d) < n:
        x = s.recv(min(n - len(d), 1 << 20))
        if not x: raise ConnectionError
        d += x
    return bytes(d)

def servir(s):
    s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    version, code, _ = struct.unpack('>HHI', tout(s, 8))
    if code == 0x8005: return s.sendall(struct.pack('>HHII', 0x0111, 5, 0, 1) + FICHE + b'\x06\x01\x01\0')
    if code != 0x8003: return
    bus = tout(s, 32).rstrip(b'\0')
    if bus != b'1-1': return s.sendall(struct.pack('>HHI', 0x0111, 3, 1))
    s.sendall(struct.pack('>HHI', 0x0111, 3, 0) + FICHE); dire('branchée')
    m, attente = Mtp(), []
    def rendre(seq, etat, n, d=b''): s.sendall(struct.pack('>IIIIIiIIII8x', 3, seq, 0, 0, 0, etat, n, 0, 0, 0) + d)
    while True:
        t = tout(s, 48)
        cmd, seq, _, entrant, ep = struct.unpack_from('>5I', t)
        if cmd == 2:
            vise = struct.unpack_from('>I', t, 20)[0]; avant = len(attente)
            attente[:] = [a for a in attente if a[0] != vise]
            s.sendall(struct.pack('>IIIIIi24x', 4, seq, 0, 0, 0, -104 if len(attente) < avant else 0)); continue
        n = struct.unpack_from('>I', t, 24)[0]
        donnees = tout(s, n) if not entrant and n else b''
        if ep == 0:
            d = controle(m, t[40:48], donnees)
            if d is None: dire('refus', t[40:48].hex()); rendre(seq, -32, 0)
            else: rendre(seq, 0, len(d) if entrant else n, d if entrant else b'')
        elif not entrant: m.entrer(donnees); rendre(seq, 0, n)
        elif ep == 1: attente.append((seq, n))
        # Point 3 (événements) : jamais rien à dire, mais Windows peut retirer sa demande.
        else: attente.insert(0, (seq, 0))
        for a in [a for a in attente if a[1]]:
            d = m.lire(a[1])
            if d is None: break
            attente.remove(a); rendre(a[0], 0, len(d), d)

if __name__ == '__main__':
    ecoute = socket.create_server(('127.0.0.1', 3240)); dire('prête')
    while True:
        s, _ = ecoute.accept()
        try: servir(s)
        except (ConnectionError, OSError): dire('débranchée')
        finally: s.close()
