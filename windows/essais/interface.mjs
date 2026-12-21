// Pilote la vraie application installée, comme un utilisateur, avec un faux Edge.
//   node interface.mjs <mapaqui.exe> <dossier de captures>
// Le faux Edge est un disque monté par l'essai ; TOPO_DONNEES et TOPO_FICHIER viennent de l'environnement.
import { chromium } from 'playwright-core';
import { spawn, spawnSync } from 'child_process';
import assert from 'assert';
import fs from 'fs';

const [exe, sortie] = process.argv.slice(2);
fs.mkdirSync(sortie, { recursive: true });
const app = spawn(exe, { env: { ...process.env, TOPO_PORT: '9222' }, stdio: 'inherit' });
let fini = false;
app.on('exit', c => { fini = true; console.log('application fermée, code', c); });
let nav;
for (let i = 0; !nav && i < 60; i++) { await new Promise(r => setTimeout(r, 1000)); nav = await chromium.connectOverCDP('http://127.0.0.1:9222').catch(() => null); }
if (!nav) {
  // De quoi comprendre : programmes en cours, port, image du bureau
  const ps = c => spawnSync('pwsh', ['-NoProfile', '-Command', c], { encoding: 'utf8' }).stdout;
  console.log('fermée :', fini, ps(`Get-CimInstance Win32_Process | Where-Object Name -match 'mapaqui|webview' | Format-List ProcessId, Name, CommandLine; Get-NetTCPConnection -LocalPort 9222 -ErrorAction Ignore | Format-List`));
  console.log(ps(`Get-Process mapaqui -ErrorAction Ignore | Format-List MainWindowTitle, Responding
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing; $b = New-Object Drawing.Bitmap 1920, 1080; [Drawing.Graphics]::FromImage($b).CopyFromScreen(0, 0, 0, 0, $b.Size); $b.Save('${sortie}\\bureau.png')`));
  app.kill(); throw new Error("la fenêtre ne s'est pas ouverte");
}
// Le port répond parfois avant que la page existe.
let p;
for (let i = 0; !p && i < 60; i++) { p = nav.contexts()[0]?.pages()[0]; if (!p) await new Promise(r => setTimeout(r, 500)); }
assert(p, "la fenêtre est ouverte, mais sans page");
await p.waitForLoadState();
const erreurs = [];
p.on('console', m => m.type() === 'error' && erreurs.push(m.text())); p.on('pageerror', e => erreurs.push(String(e)));
let n = 0;
const photo = async t => { await p.screenshot({ path: `${sortie}/${++n}-${t}.png` }); console.log('vu :', t); };
const attendre = (t, ms = 30000) => p.locator('footer').first().getByText(t).first().waitFor({ timeout: ms });

try {
  await attendre('Edge 1040', 60000);
  await p.waitForTimeout(4000); // fond de carte
  assert(await p.locator('.leaflet-tile-loaded').count() > 3, 'pas de fond de carte');
  await photo('accueil');
  // Toute la fenêtre doit tenir à l'écran : sur un petit portable, « Créer la carte » serait sinon caché.
  const e = await p.evaluate(() => [screenY + outerHeight, screen.availTop + screen.availHeight, screenX + outerWidth, screen.availLeft + screen.availWidth]);
  console.log('bas et droite de la fenêtre, puis de l\'écran :', e);
  assert(e[0] <= e[1] + 10 && e[2] <= e[3] + 10, "la fenêtre dépasse de l'écran");

  // Fonds Garmin protégés, copie sur le PC
  await p.click('#gerer');
  await p.getByText("Fonds Garmin d'origine, protégés").waitFor();
  assert.equal(await p.locator('.fiche input').count(), 1, 'une seule carte doit pouvoir être cochée');
  await photo('gestion');
  await p.getByRole('button', { name: 'Enregistrer MapEssai sur le PC' }).click();
  await p.locator('#supprimer').waitFor();
  await p.waitForTimeout(1500);
  assert(fs.existsSync(process.env.TOPO_FICHIER), 'copie absente');
  await p.getByRole('button', { name: 'Fermer' }).click();

  // Création puis annulation
  await p.fill('#nom', 'Essai Été');
  await p.getByRole('button', { name: 'Créer la carte' }).click();
  await attendre(/Étape \d sur 3/);
  await p.getByRole('button', { name: 'Annuler' }).click();
  await p.getByRole('button', { name: 'Créer la carte' }).waitFor();

  // Création complète, envoi
  await p.getByRole('button', { name: 'Créer la carte' }).click();
  await attendre(/Étape 3 sur 3/, 240000);
  await photo('creation');
  await attendre('Carte prête', 240000);
  await photo('prete');
  await p.getByRole('button', { name: "Envoyer à l'Edge" }).click();
  await attendre("Carte copiée sur l'Edge", 120000);
  await photo('envoyee');

  // La carte se refait avec les mêmes réglages, puis remplace l'ancienne
  await p.click('#gerer');
  const essai = p.locator('#gestion .fiche', { hasText: 'Essai Ete' });
  await essai.getByText(/Créée avec Mapaqui le/).waitFor();
  await photo('date');
  await essai.getByRole('button', { name: 'Refaire' }).click();
  await attendre('Carte prête', 480000);
  assert.equal(await p.inputValue('#nom'), 'Essai Été');
  await p.getByRole('button', { name: "Remplacer sur l'Edge" }).click();
  await attendre("Carte copiée sur l'Edge", 120000);

  // Suppression, d'abord refusée puis confirmée
  await p.click('#gerer');
  await p.getByRole('checkbox', { name: 'Sélectionner Essai Ete' }).click();
  await p.click('#supprimer');
  await p.locator('#question').getByRole('button', { name: 'Annuler' }).click();
  assert.equal(await p.locator('.fiche').getByText('Essai Ete').count(), 1);
  await p.click('#supprimer');
  await photo('suppression');
  await p.getByRole('button', { name: 'Supprimer la carte' }).click();
  await p.locator('.fiche').getByText('Essai Ete').waitFor({ state: 'detached' });
  await p.getByRole('button', { name: 'Fermer' }).click();

  // Pays, recherche, satellite, sombre
  await p.locator('#etendue').getByText('Pays ou région').click();
  await p.click('#bouton-region');
  await p.fill('#regions input', 'andorre');
  await photo('pays');
  await p.keyboard.press('Enter');
  await p.waitForTimeout(300);
  assert(!await p.locator('#regions').isVisible(), 'la liste des pays est restée ouverte');
  await p.locator('#info-etendue').getByText(/à télécharger|sur ce PC/).waitFor();
  await p.fill('#recherche input', 'Canigou');
  await p.locator('#resultats button').first().waitFor();
  await photo('recherche');
  await p.locator('#resultats button').first().click();
  await p.click('#bouton-fond');
  await p.locator('#fond').getByText('Satellite').click();
  await p.emulateMedia({ colorScheme: 'dark' });
  await p.waitForTimeout(4000);
  await photo('sombre');
  // Tracés : en ligne droite, pour ne dépendre que du relief
  await p.locator('#onglet').getByText('Tracé').click();
  await p.locator('#suivre').getByText('Ligne droite').click();
  await p.fill('#nom-trace', "Tour d'été");
  const cadre = await p.locator('#carte').boundingBox(), poser = (x, y) => p.mouse.click(cadre.x + cadre.width * x, cadre.y + cadre.height * y);
  await poser(.4, .5);
  await p.locator('.etape').waitFor();
  await poser(.6, .6);
  await p.locator('#profil svg').waitFor({ timeout: 60000 });
  await photo('trace');
  // Rythme, pentes, Mes tracés
  const duree = async () => (await p.locator('#chiffres div').nth(3).innerText()).split('\n')[0];
  const avant = await duree();
  await p.getByRole('button', { name: 'Mon rythme…' }).click();
  await p.fill('#r-plat', '2'); await p.fill('#r-montee', '200');
  await p.getByRole('button', { name: 'Valider' }).click();
  assert.notEqual(await duree(), avant, 'la durée ne suit pas le rythme');
  await p.getByText(/Ton rythme : 2 km\/h/).waitFor();
  await p.locator('#ligne-pentes').click();
  await p.locator('#legende-pentes').waitFor();
  assert(await p.locator('#profil path.trait').count() > 1, 'profil sans couleurs de pente');
  await photo('pentes');
  await p.click('#t-enregistrer');
  await p.locator('#t-enregistrer', { hasText: 'Enregistré' }).waitFor();
  await p.click('#t-effacer');
  await p.click('#t-ouvrir');
  await p.locator('#mes-traces .fiche', { hasText: "Tour d'été" }).waitFor();
  await photo('mes-traces');
  await p.locator('#mes-traces').getByRole('button', { name: 'Ouvrir' }).click();
  await p.locator('#profil svg').waitFor();
  assert.equal(await p.inputValue('#nom-trace'), "Tour d'été");
  await p.locator('#action').getByText(/Envoyer/).click();
  await p.getByText('Tracé envoyé').waitFor({ timeout: 60000 });
  await p.click('#gerer');
  const ligne = p.locator('#gestion .fiche', { hasText: /Tour d.[ée]t[ée]/ });
  await ligne.locator('input').waitFor({ timeout: 60000 });
  await photo('traces');
  await ligne.locator('input').check();
  await p.click('#supprimer');
  await p.getByText('Supprimer le tracé').click();
  await p.locator('#gestion').getByText('Aucun tracé').waitFor({ timeout: 60000 });
  assert.deepEqual(erreurs, []);
  console.log("INTERFACE : tout s'est passé comme prévu");
} catch (e) {
  await photo('echec').catch(() => {});
  console.log(await p.locator('body').innerText().catch(() => ''), erreurs);
  process.exitCode = 1; console.error(e);
}
await nav.close().catch(() => {});
if (!fini) app.kill();
setTimeout(() => process.exit(), 1500);
