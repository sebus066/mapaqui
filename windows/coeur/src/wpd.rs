//! Liaison MTP par l'API « Windows Portable Devices », celle de l'Explorateur : aucun pilote à installer.
use crate::appareil::{est_trace, modifiable, texte, transvaser, Marque, Mtp, Objet};
use crate::{Res, Souci};
use std::io::{Read, Write};
use windows::core::{Interface, GUID, PWSTR};
use windows::Win32::Devices::PortableDevices::*;
use windows::Win32::Foundation::PROPERTYKEY;
use windows::Win32::System::Com::StructuredStorage::{PROPVARIANT, PROPVARIANT_0, PROPVARIANT_0_0, PROPVARIANT_0_0_0};
use windows::Win32::System::Variant::VT_LPWSTR;
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CoTaskMemFree, IStream, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, STGC_DEFAULT, STGM_READ};
use windows_core::HSTRING;

type W<T> = windows::core::Result<T>;

pub fn ouvrir() -> Res<Option<Box<dyn Mtp>>> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED); // sans effet si ce fil l'a déjà fait
        // Absent de certaines éditions de Windows : il n'y a alors aucun appareil à voir.
        let Ok(g) = CoCreateInstance::<_, IPortableDeviceManager>(&PortableDeviceManager, None, CLSCTX_INPROC_SERVER) else { return Ok(None) };
        let _ = g.RefreshDeviceList();
        let mut n = 0;
        if g.GetDevices(std::ptr::null_mut(), &mut n).is_err() || n == 0 { return Ok(None) }
        let mut ids = vec![PWSTR::null(); n as usize];
        if g.GetDevices(ids.as_mut_ptr(), &mut n).is_err() { return Ok(None) }
        let ids: Vec<String> = ids.into_iter().take(n as usize).filter(|p| !p.is_null()).map(|p| lire_et_liberer(p)).collect();
        let Some((id, marque)) = ids.into_iter().find_map(|i| marque(&i).map(|m| (i, m))) else { return Ok(None) };
        Appareil::ouvrir(&id, marque).map(|a| Some(Box::new(a) as Box<dyn Mtp>)).map_err(|e| { if cfg!(feature = "essai-wpd") { eprintln!("ouverture : {e:?}") } texte("occupee") })
    }
}

/// D'après l'identifiant USB du fabricant : « \\?\usb#vid_091e&pid_… ».
fn marque(id: &str) -> Option<Marque> {
    let i = id.to_lowercase();
    if i.contains("vid_091e") { Some(Marque::Garmin) } else if i.contains("vid_0da4") { Some(Marque::Polar) } else { None }
}

unsafe fn lire_et_liberer(p: PWSTR) -> String {
    let s = if p.is_null() { String::new() } else { String::from_utf16_lossy(p.as_wide()) };
    CoTaskMemFree(Some(p.0 as _));
    s
}

struct Appareil { appareil: IPortableDevice, contenu: IPortableDeviceContent, marque: Marque, modele: String, stock: String, dossier: String }
impl Drop for Appareil { fn drop(&mut self) { unsafe { let _ = self.appareil.Close(); } } }

struct Infos { nom: String, octets: u64, genre: GUID, categorie: GUID }

impl Appareil {
    unsafe fn ouvrir(id: &str, marque: Marque) -> W<Appareil> {
        let client: IPortableDeviceValues = CoCreateInstance(&PortableDeviceValues, None, CLSCTX_INPROC_SERVER)?;
        client.SetStringValue(&WPD_CLIENT_NAME, &HSTRING::from("Mapaqui"))?;
        client.SetUnsignedIntegerValue(&WPD_CLIENT_MAJOR_VERSION, 0)?;
        client.SetUnsignedIntegerValue(&WPD_CLIENT_MINOR_VERSION, 4)?;
        client.SetUnsignedIntegerValue(&WPD_CLIENT_REVISION, 0)?;
        client.SetUnsignedIntegerValue(&WPD_CLIENT_SECURITY_QUALITY_OF_SERVICE, 0x0002_0000)?; // SECURITY_IMPERSONATION
        let appareil: IPortableDevice = CoCreateInstance(&PortableDeviceFTM, None, CLSCTX_INPROC_SERVER)?;
        appareil.Open(&HSTRING::from(id), &client)?;
        let contenu = appareil.Content()?;
        let mut a = Appareil { appareil, contenu, marque, modele: String::new(), stock: String::new(), dossier: String::new() };
        let v = a.contenu.Properties()?.GetValues(&HSTRING::from("DEVICE"), &cles(&[WPD_DEVICE_MODEL, WPD_DEVICE_FRIENDLY_NAME])?)?;
        a.modele = [WPD_DEVICE_MODEL, WPD_DEVICE_FRIENDLY_NAME].iter().map(|k| texte_de(&v, k)).find(|t| !t.is_empty())
            .unwrap_or_else(|| if marque == Marque::Polar { "Polar" } else { "Garmin" }.into());
        // Premier stockage qui contient un dossier GARMIN ; Polar range ses cartes à la racine du stockage.
        for id in a.enfants("DEVICE")? {
            let i = a.infos(&id)?;
            if i.genre != WPD_CONTENT_TYPE_FUNCTIONAL_OBJECT || i.categorie != WPD_FUNCTIONAL_CATEGORY_STORAGE { continue }
            let d = if marque == Marque::Polar { Some(id.clone()) } else {
                a.sous_dossier(&id, "GARMIN")?
            };
            if let Some(d) = d { a.stock = id; a.dossier = d; return Ok(a) }
        }
        // Une montre verrouillée ou pas encore prête ne montre aucun stockage.
        Err(windows::Win32::Foundation::ERROR_NOT_READY.into())
    }

    unsafe fn sous_dossier(&self, dans: &str, nom: &str) -> W<Option<String>> {
        for e in self.enfants(dans)? {
            let i = self.infos(&e)?;
            if i.genre == WPD_CONTENT_TYPE_FOLDER && i.nom.eq_ignore_ascii_case(nom) { return Ok(Some(e)) }
        }
        Ok(None)
    }

    unsafe fn fichiers(&self, dossier: &str) -> W<Vec<Objet>> {
        let mut l = Vec::new();
        for id in self.enfants(dossier)? {
            let i = self.infos(&id)?;
            if i.genre != WPD_CONTENT_TYPE_FOLDER && i.genre != WPD_CONTENT_TYPE_FUNCTIONAL_OBJECT { l.push(Objet { id, nom: i.nom, octets: i.octets }) }
        }
        Ok(l)
    }

    unsafe fn enfants(&self, id: &str) -> W<Vec<String>> {
        let e = self.contenu.EnumObjects(0, &HSTRING::from(id), None)?;
        let mut tout = Vec::new();
        loop {
            let (mut t, mut n) = ([PWSTR::null(); 32], 0);
            let r = e.Next(&mut t, &mut n);
            r.ok()?;
            for p in &t[..n as usize] { tout.push(lire_et_liberer(*p)) }
            if n == 0 || r.0 != 0 { return Ok(tout) } // S_FALSE : fin de la liste
        }
    }

    unsafe fn infos(&self, id: &str) -> W<Infos> {
        let v = self.contenu.Properties()?.GetValues(&HSTRING::from(id), &cles(&[WPD_OBJECT_ORIGINAL_FILE_NAME, WPD_OBJECT_NAME, WPD_OBJECT_SIZE, WPD_OBJECT_CONTENT_TYPE, WPD_FUNCTIONAL_OBJECT_CATEGORY])?)?;
        let nom = texte_de(&v, &WPD_OBJECT_ORIGINAL_FILE_NAME);
        Ok(Infos {
            nom: if nom.is_empty() { texte_de(&v, &WPD_OBJECT_NAME) } else { nom },
            octets: v.GetUnsignedLargeIntegerValue(&WPD_OBJECT_SIZE).unwrap_or(0),
            genre: v.GetGuidValue(&WPD_OBJECT_CONTENT_TYPE).unwrap_or_default(),
            categorie: v.GetGuidValue(&WPD_FUNCTIONAL_OBJECT_CATEGORY).unwrap_or_default(),
        })
    }

    unsafe fn ecrire_(&self, dossier: &str, nom: &str, octets: u64, de: &mut dyn Read, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()> {
        let flux = (|| -> W<(IStream, u32)> {
            let v: IPortableDeviceValues = CoCreateInstance(&PortableDeviceValues, None, CLSCTX_INPROC_SERVER)?;
            v.SetStringValue(&WPD_OBJECT_PARENT_ID, &HSTRING::from(dossier))?;
            v.SetUnsignedLargeIntegerValue(&WPD_OBJECT_SIZE, octets)?;
            v.SetStringValue(&WPD_OBJECT_ORIGINAL_FILE_NAME, &HSTRING::from(nom))?;
            v.SetStringValue(&WPD_OBJECT_NAME, &HSTRING::from(nom))?;
            v.SetGuidValue(&WPD_OBJECT_CONTENT_TYPE, &WPD_CONTENT_TYPE_GENERIC_FILE)?;
            v.SetGuidValue(&WPD_OBJECT_FORMAT, &WPD_OBJECT_FORMAT_UNSPECIFIED)?;
            let (mut f, mut bloc) = (None, 0);
            self.contenu.CreateObjectWithPropertiesAndData(&v, &mut f, &mut bloc, std::ptr::null_mut())?;
            Ok((f.ok_or_else(windows::core::Error::empty)?, bloc))
        })().map_err(com)?;
        let r = transvaser(&mut Blocs(de, taille_bloc(flux.1)), &mut Flux(&flux.0), avance);
        if r.is_err() {
            // Arrêt net : l'appareil jette le fichier commencé.
            if let Ok(d) = flux.0.cast::<IPortableDeviceDataStream>() { let _ = d.Cancel(); }
            return r;
        }
        flux.0.Commit(STGC_DEFAULT).map_err(com)
    }

    unsafe fn lire_(&self, o: &Objet, vers: &mut dyn Write, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()> {
        let (mut bloc, mut f) = (0, None);
        self.contenu.Transfer().and_then(|t| t.GetStream(&HSTRING::from(&o.id), &WPD_RESOURCE_DEFAULT, STGM_READ.0, &mut bloc, &mut f)).map_err(com)?;
        let f = f.ok_or_else(|| Souci::new("flux absent"))?;
        transvaser(&mut Blocs(&mut Flux(&f), taille_bloc(bloc)), vers, avance)
    }

    unsafe fn supprimer_(&self, o: &Objet) -> W<()> {
        let l: IPortableDevicePropVariantCollection = CoCreateInstance(&PortableDevicePropVariantCollection, None, CLSCTX_INPROC_SERVER)?;
        l.Add(&chaine(&o.id)?)?;
        // Sans récursion : un dossier plein ne pourrait pas partir avec.
        self.contenu.Delete(PORTABLE_DEVICE_DELETE_NO_RECURSION.0 as u32, &l, std::ptr::null_mut())
    }
}

impl Mtp for Appareil {
    fn marque(&self) -> Marque { self.marque }
    fn modele(&self) -> String { self.modele.clone() }
    fn place(&self) -> Res<(u64, u64)> {
        unsafe {
            let v = self.contenu.Properties().and_then(|p| p.GetValues(&HSTRING::from(&self.stock), &cles(&[WPD_STORAGE_CAPACITY, WPD_STORAGE_FREE_SPACE_IN_BYTES])?)).map_err(|_| texte("occupee"))?;
            Ok((v.GetUnsignedLargeIntegerValue(&WPD_STORAGE_CAPACITY).unwrap_or(0), v.GetUnsignedLargeIntegerValue(&WPD_STORAGE_FREE_SPACE_IN_BYTES).unwrap_or(0)))
        }
    }
    fn lister(&self) -> Res<Vec<Objet>> { unsafe { self.fichiers(&self.dossier).map_err(|_| texte("occupee")) } }
    fn lister_dans(&self, dossier: &str) -> Res<Option<Vec<Objet>>> {
        unsafe { self.sous_dossier(&self.dossier, dossier).and_then(|d| d.map(|d| self.fichiers(&d)).transpose()).map_err(|_| texte("occupee")) }
    }
    fn lire(&self, o: &Objet, vers: &mut dyn Write, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()> { unsafe { self.lire_(o, vers, avance) } }
    fn ecrire(&self, dossier: Option<&str>, nom: &str, octets: u64, de: &mut dyn Read, avance: &mut dyn FnMut(u64) -> Res<()>) -> Res<()> {
        unsafe {
            let sous = match dossier { Some(d) => Some(self.sous_dossier(&self.dossier, d).map_err(com)?.ok_or_else(|| texte("parcours"))?), None => None };
            self.ecrire_(sous.as_ref().unwrap_or(&self.dossier), nom, octets, de, avance)
        }
    }
    fn supprimer(&self, o: &Objet) -> Res<()> {
        unsafe {
            // Dernière vérification, juste avant le geste : l'identifiant désigne-t-il toujours ce fichier ?
            let i = self.infos(&o.id).map_err(com)?;
            if i.nom != o.nom || i.octets != o.octets || !(modifiable(&i.nom) || est_trace(&i.nom)) || i.genre == WPD_CONTENT_TYPE_FOLDER { return Err(texte("introuvable")) }
            self.supprimer_(o).map_err(com)
        }
    }
}

fn com(e: windows::core::Error) -> Souci { Souci::new(e.to_string()) }
/// Taille conseillée par le pilote, ramenée à un multiple raisonnable.
fn taille_bloc(b: u32) -> usize { let b = (b as usize).clamp(1 << 14, 1 << 20); b * ((1 << 20) / b) }

struct Blocs<'a>(&'a mut dyn Read, usize);
impl Read for Blocs<'_> { fn read(&mut self, t: &mut [u8]) -> std::io::Result<usize> { let n = t.len().min(self.1); self.0.read(&mut t[..n]) } }

struct Flux<'a>(&'a IStream);
impl Read for Flux<'_> {
    fn read(&mut self, t: &mut [u8]) -> std::io::Result<usize> {
        let mut n = 0;
        unsafe { self.0.Read(t.as_mut_ptr() as _, t.len() as u32, Some(&mut n)).ok().map_err(std::io::Error::other)?; }
        Ok(n as usize)
    }
}
impl Write for Flux<'_> {
    fn write(&mut self, t: &[u8]) -> std::io::Result<usize> {
        let mut n = 0;
        unsafe { self.0.Write(t.as_ptr() as _, t.len() as u32, Some(&mut n)).ok().map_err(std::io::Error::other)?; }
        Ok(n as usize)
    }
    fn flush(&mut self) -> std::io::Result<()> { Ok(()) }
}

unsafe fn cles(k: &[PROPERTYKEY]) -> W<IPortableDeviceKeyCollection> {
    let c: IPortableDeviceKeyCollection = CoCreateInstance(&PortableDeviceKeyCollection, None, CLSCTX_INPROC_SERVER)?;
    for x in k { c.Add(x)? }
    Ok(c)
}
unsafe fn texte_de(v: &IPortableDeviceValues, k: &PROPERTYKEY) -> String { v.GetStringValue(k).map(|p| lire_et_liberer(p)).unwrap_or_default() }

/// Texte sous la forme attendue par l'API (VT_LPWSTR). La mémoire est rendue par la destruction du PROPVARIANT.
unsafe fn chaine(s: &str) -> W<PROPVARIANT> {
    use std::mem::ManuallyDrop;
    let p = windows::Win32::UI::Shell::SHStrDupW(&HSTRING::from(s))?;
    Ok(PROPVARIANT { Anonymous: PROPVARIANT_0 { Anonymous: ManuallyDrop::new(PROPVARIANT_0_0 { vt: VT_LPWSTR, wReserved1: 0, wReserved2: 0, wReserved3: 0, Anonymous: PROPVARIANT_0_0_0 { pwszVal: p } }) } })
}
