// Fait une vraie mise à jour de l'application installée : une fausse version 9.9.9, servie ici, qui contient le même installateur.
//   node maj.mjs <mapaqui.exe> <installateur.exe> <dossier de captures>
import { chromium } from 'playwright-core';
import { spawn, spawnSync } from 'child_process';
import assert from 'assert';
import crypto from 'crypto';
import fs from 'fs';
import http from 'http';

const [exe, setup, sortie] = process.argv.slice(2);
const attendre = ms => new Promise(r => setTimeout(r, ms)), somme = f => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
const programmes = () => spawnSync('pwsh', ['-NoProfile', '-Command', "(Get-Process mapaqui -ErrorAction Ignore).Id -join ' '"], { encoding: 'utf8' }).stdout.trim().split(' ').filter(Boolean).map(Number);
const octets = fs.readFileSync(setup), base = 'http://127.0.0.1:8123';
const s = http.createServer((q, r) => q.url === '/setup.exe' ? r.end(octets) : r.end(JSON.stringify({
  tag_name: 'v9.9.9', assets: [{ name: 'Mapaqui-9.9.9-Windows-x64-setup.exe', size: octets.length, digest: 'sha256:' + somme(setup), browser_download_url: base + '/setup.exe' }] }))).listen(8123, '127.0.0.1');

// Un octet de plus : le programme marche pareil, et on voit s'il a vraiment été remplacé.
const neuf = somme(exe);
fs.appendFileSync(exe, 'x');
assert.notEqual(somme(exe), neuf);
const app = spawn(exe, { env: { ...process.env, TOPO_PORT: '9223', TOPO_MAJ: base + '/latest' }, stdio: 'inherit' });
let fermee = false;
app.on('exit', () => fermee = true);
try {
  let p;
  for (let i = 0; !p && i < 90; i++) { await attendre(1000); p = await chromium.connectOverCDP('http://127.0.0.1:9223').then(n => n.contexts()[0]?.pages()[0]).catch(() => null); }
  assert(p, "la fenêtre ne s'est pas ouverte");
  await p.getByText('Mapaqui 9.9.9 est disponible').waitFor({ timeout: 30000 });
  await p.screenshot({ path: `${sortie}/maj.png` });
  await p.locator('#question').getByRole('button', { name: 'Mettre à jour' }).click();
  let ouvertes = [];
  for (let i = 0; i < 90; i++) { await attendre(1000); ouvertes = programmes(); if (fermee && ouvertes.length && somme(exe) === neuf) break; }
  assert(fermee, "l'ancienne application ne s'est pas fermée");
  assert.equal(somme(exe), neuf, "l'application n'a pas été remplacée");
  assert(ouvertes.length && !ouvertes.includes(app.pid), "l'application ne s'est pas rouverte");
  console.log("MISE À JOUR : tout s'est passé comme prévu");
} catch (e) { console.error(e); process.exitCode = 1; }
s.close();
for (const id of programmes()) spawnSync('taskkill', ['/PID', String(id), '/T', '/F']);
setTimeout(() => process.exit(), 1500);
