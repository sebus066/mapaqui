//! Petits services : réseau, programmes, place libre, mémoire.
use crate::{Res, Souci};
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

pub fn web() -> &'static ureq::Agent {
    static A: OnceLock<ureq::Agent> = OnceLock::new();
    A.get_or_init(|| ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(20))
        .timeout_read(Duration::from_secs(60))
        .max_idle_connections_per_host(20)
        .user_agent(concat!("Mapaqui/", env!("CARGO_PKG_VERSION")))
        .build())
}

/// Attente que l'utilisateur peut interrompre.
pub fn pause(annule: &AtomicBool, secondes: u64) -> Res<()> {
    let fin = Instant::now() + Duration::from_secs(secondes);
    while Instant::now() < fin {
        if annule.load(Ordering::Relaxed) { return Err(Souci::Annule) }
        std::thread::sleep(Duration::from_millis(100));
    }
    Ok(())
}

/// Lance un programme sans fenêtre, garde sa sortie, l'arrête si l'utilisateur annule. `mesure` est appelée chaque seconde.
pub fn lancer(cmd: &mut Command, annule: &AtomicBool, mut mesure: impl FnMut()) -> Res<(bool, String)> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000 | 0x0000_4000); // sans console, priorité un peu réduite : le PC reste utilisable
    }
    let mut p = cmd.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn()?;
    fn lire(mut t: impl std::io::Read + Send + 'static) -> std::thread::JoinHandle<Vec<u8>> {
        std::thread::spawn(move || { let mut v = Vec::new(); let _ = t.read_to_end(&mut v); v })
    }
    let (a, b) = (lire(p.stdout.take().unwrap()), lire(p.stderr.take().unwrap()));
    let mut dernier = Instant::now();
    let fin = loop {
        if annule.load(Ordering::Relaxed) { let _ = p.kill(); let _ = p.wait(); break None }
        if let Some(s) = p.try_wait()? { break Some(s) }
        if dernier.elapsed() > Duration::from_secs(1) { mesure(); dernier = Instant::now() }
        std::thread::sleep(Duration::from_millis(60));
    };
    let mut tout = String::from_utf8_lossy(&a.join().unwrap_or_default()).into_owned();
    tout += &String::from_utf8_lossy(&b.join().unwrap_or_default());
    fin.map(|s| (s.success(), tout)).ok_or(Souci::Annule)
}

pub fn fin_de(s: &str, n: usize) -> String {
    let t: Vec<char> = s.chars().collect();
    t[t.len().saturating_sub(n)..].iter().collect()
}

pub fn libre(d: &Path) -> u64 { fs4::available_space(d).unwrap_or(u64::MAX) }
pub fn taille(f: &Path) -> u64 { std::fs::metadata(f).map(|m| m.len()).unwrap_or(0) }
pub fn coeurs() -> usize { std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4) }

/// Gigaoctets accordés à Java : la moitié de la mémoire du PC, entre 3 et 14 (moins sur un petit PC).
pub fn memoire() -> u64 {
    let go = memoire_physique() / 1_073_741_824;
    (go / 2).clamp(if go < 6 { 2 } else { 3 }, 14)
}

#[cfg(windows)]
fn memoire_physique() -> u64 {
    use windows::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
    let mut m = MEMORYSTATUSEX { dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
    // Arrondi : Windows annonce un peu moins que la mémoire installée.
    unsafe { if GlobalMemoryStatusEx(&mut m).is_ok() { m.ullTotalPhys + (1 << 29) } else { 8 << 30 } }
}
#[cfg(not(windows))]
fn memoire_physique() -> u64 {
    Command::new("/usr/sbin/sysctl").args(["-n", "hw.memsize"]).output().ok()
        .and_then(|o| String::from_utf8_lossy(&o.stdout).trim().parse().ok()).unwrap_or(8 << 30)
}

/// Empêche le PC de s'endormir tant que la valeur existe.
pub struct Eveil(());
impl Eveil {
    pub fn new() -> Self { Self::regler(true); Eveil(()) }
    #[cfg(windows)]
    fn regler(actif: bool) {
        use windows::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_SYSTEM_REQUIRED};
        unsafe { SetThreadExecutionState(if actif { ES_CONTINUOUS | ES_SYSTEM_REQUIRED } else { ES_CONTINUOUS }); }
    }
    #[cfg(not(windows))]
    fn regler(_: bool) {}
}
impl Default for Eveil { fn default() -> Self { Self::new() } }
impl Drop for Eveil { fn drop(&mut self) { Self::regler(false) } }

/// Les programmes lancés (Java) s'arrêtent avec l'application, même si elle est fermée brutalement.
#[cfg(windows)]
pub fn lier_les_enfants() {
    use windows::Win32::System::{JobObjects::*, Threading::GetCurrentProcess};
    unsafe {
        let Ok(j) = CreateJobObjectW(None, None) else { return };
        let mut i = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        i.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        let _ = SetInformationJobObject(j, JobObjectExtendedLimitInformation, &i as *const _ as _, std::mem::size_of_val(&i) as u32);
        let _ = AssignProcessToJobObject(j, GetCurrentProcess());
        // La poignée reste ouverte volontairement : Windows la ferme avec l'application.
        GROUPE.store(j.0, Ordering::SeqCst);
    }
}
#[cfg(windows)]
static GROUPE: std::sync::atomic::AtomicPtr<std::ffi::c_void> = std::sync::atomic::AtomicPtr::new(std::ptr::null_mut());

/// Les programmes lancés survivront à l'application : pour l'installateur d'une mise à jour.
#[cfg(windows)]
pub fn liberer_les_enfants() {
    use windows::Win32::{Foundation::HANDLE, System::JobObjects::*};
    let j = GROUPE.load(Ordering::SeqCst);
    if j.is_null() { return }
    let i = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
    unsafe { let _ = SetInformationJobObject(HANDLE(j), JobObjectExtendedLimitInformation, &i as *const _ as _, std::mem::size_of_val(&i) as u32); }
}
#[cfg(not(windows))]
pub fn lier_les_enfants() {}

/// « Forêt » -> « Foret »
pub fn sans_accents(s: &str) -> String {
    use unicode_normalization::{char::is_combining_mark, UnicodeNormalization};
    s.nfd().filter(|c| !is_combining_mark(*c)).nfc().collect()
}
