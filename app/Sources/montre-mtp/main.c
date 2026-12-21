// Liaison USB (MTP) avec la montre. Sortie : une ligne par information, champs séparés par des tabulations.
//   montre-mtp info
//   montre-mtp envoyer <fichier> <nom sur la montre>
//   montre-mtp supprimer <nom sur la montre> <taille attendue>
//   montre-mtp recuperer <nom sur la montre> <fichier à créer>
//   montre-mtp envoyer-trace <fichier> <nom.fit>   (parcours, déposé dans GARMIN/NewFiles : l'appareil le range lui-même)
//   montre-mtp traces <dossier du Mac>      (liste les parcours et les copie dans ce dossier)
//   montre-mtp supprimer-trace <Courses|NewFiles> <nom.fit> <copie sur le Mac>
//   montre-mtp envoyer-polar <fichier>      (carte officielle téléchargée depuis Polar Flow)
// Par sécurité, seules les cartes « .img » ajoutées peuvent être touchées, jamais les fonds livrés par Garmin.
// Un parcours n'est supprimé que dans Courses ou NewFiles, et si son contenu est identique à la copie montrée à l'utilisateur.
// Aucun fichier de l'appareil n'est jamais remplacé.
#include <CoreFoundation/CoreFoundation.h>
#include <ctype.h>
#include <libmtp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

#define GARMIN 0x091e
#define POLAR 0x0da4

static int echec(const char *code, const char *detail) {
    printf("ERREUR\t%s\t%s\n", code, detail ? detail : "");
    fflush(stdout);
    return 1;
}

static int est_img(const char *n) {
    size_t l = n ? strlen(n) : 0;
    return l > 4 && strcasecmp(n + l - 4, ".img") == 0;
}

// Fonds livrés par Garmin : gmap*.img et D1234567A.img (même règle que CarteMontre.deGarmin).
static int est_garmin(const char *n) {
    if (!strncasecmp(n, "gmap", 4)) return 1;
    if (strlen(n) != 13 || tolower((unsigned char)n[0]) != 'd' || !isalpha((unsigned char)n[8])) return 0;
    for (int i = 1; i < 8; i++) if (!isdigit((unsigned char)n[i])) return 0;
    return 1;
}

static int est_ajoutee(const char *n) {
    return est_img(n) && n[0] != '.' && !est_garmin(n) && !strpbrk(n, "/\\\t\n");
}

static int est_trace(const char *n) {
    size_t l = strlen(n);
    return l > 4 && strcasecmp(n + l - 4, ".fit") == 0 && n[0] != '.' && !strpbrk(n, "/\\\t\n");
}

/// macOS transmet « é » en deux caractères (e + accent), la montre le garde en un seul : on rétablit cette forme.
static const char *composer(const char *n) {
    static char s[1024];
    CFMutableStringRef m = CFStringCreateMutable(NULL, 0);
    CFStringAppendCString(m, n, kCFStringEncodingUTF8);
    CFStringNormalize(m, kCFStringNormalizationFormC);
    int ok = CFStringGetCString(m, s, sizeof s, kCFStringEncodingUTF8);
    CFRelease(m);
    return ok && s[0] ? s : n;
}

/// Même nom, sans tenir compte des majuscules ni de la façon d'écrire les accents.
static int meme_nom(const char *a, const char *b) {
    if (!strcasecmp(a, b)) return 1;
    CFStringRef x = CFStringCreateWithCString(NULL, a, kCFStringEncodingUTF8), y = CFStringCreateWithCString(NULL, b, kCFStringEncodingUTF8);
    int ok = x && y && CFStringCompare(x, y, kCFCompareCaseInsensitive) == kCFCompareEqualTo;
    if (x) CFRelease(x);
    if (y) CFRelease(y);
    return ok;
}

static uint32_t sous_dossier(LIBMTP_file_t *l, const char *nom) {
    for (; l; l = l->next)
        if (l->filetype == LIBMTP_FILETYPE_FOLDER && l->filename && !strcasecmp(l->filename, nom)) return l->item_id;
    return 0;
}

static int progression(uint64_t fait, uint64_t total, void const *d) {
    static int dernier = -1;
    int pct = total ? (int)(fait * 100 / total) : 0;
    if (pct != dernier) { dernier = pct; printf("PROGRES\t%d\n", pct); fflush(stdout); }
    return 0;
}

static int identiques(const char *a, const char *b) {
    FILE *x = fopen(a, "rb"), *y = fopen(b, "rb");
    int ok = x && y, c = 0;
    while (ok && c != EOF) { c = getc(x); ok = c == getc(y); }
    if (ok && (ferror(x) || ferror(y))) ok = 0;
    if (x) fclose(x);
    if (y) fclose(y);
    return ok;
}

static void liberer(LIBMTP_file_t *f) {
    while (f) { LIBMTP_file_t *s = f->next; LIBMTP_destroy_file_t(f); f = s; }
}

#define TRACE_MAX 20000000ULL

/// Copie chaque parcours sur le Mac (sauf s'il y est déjà) et le liste. Un fichier illisible n'arrête pas les autres.
static void lister_traces(LIBMTP_mtpdevice_t *m, uint32_t stock, LIBMTP_file_t *garmin, const char *vers) {
    const char *noms[] = {"Courses", "NewFiles"};
    LIBMTP_file_t *l[2] = {NULL, NULL};
    int total = 0, fait = 0;
    for (int k = 0; k < 2; k++) {
        uint32_t d = sous_dossier(garmin, noms[k]);
        if (d) l[k] = LIBMTP_Get_Files_And_Folders(m, stock, d);
        for (LIBMTP_file_t *f = l[k]; f; f = f->next) total++;
    }
    for (int k = 0; k < 2; k++) {
        for (LIBMTP_file_t *f = l[k]; f; f = f->next) {
            progression(++fait, total, NULL);
            if (f->filetype == LIBMTP_FILETYPE_FOLDER || !f->filename || !est_trace(f->filename) || f->filesize > TRACE_MAX) continue;
            char u[4096], p[4096];
            struct stat st;
            int n = snprintf(u, sizeof u, "%s/%s-%llu-%lld-%s", vers, noms[k], (unsigned long long)f->filesize, (long long)f->modificationdate, f->filename);
            if (n < 0 || (size_t)n + 9 > sizeof p) continue;
            snprintf(p, sizeof p, "%s.partiel", u);
            if (stat(u, &st) != 0 || (uint64_t)st.st_size != f->filesize) {
                if (LIBMTP_Get_File_To_File(m, f->item_id, p, NULL, NULL) != 0 || stat(p, &st) != 0 || (uint64_t)st.st_size != f->filesize || rename(p, u) != 0) {
                    LIBMTP_Clear_Errorstack(m);
                    unlink(p);
                    u[0] = 0;
                }
            }
            printf("TRACE\t%s\t%s\t%llu\t%s\n", noms[k], f->filename, (unsigned long long)f->filesize, u);
        }
        liberer(l[k]);
    }
}

int main(int argc, char **argv) {
    if (argc < 2) return echec("usage", "info | envoyer | supprimer | recuperer");
    const char *cmd = argv[1];
    int envoyer = !strcmp(cmd, "envoyer") && argc == 4;
    int supprimer = !strcmp(cmd, "supprimer") && argc == 4;
    int recuperer = !strcmp(cmd, "recuperer") && argc == 4;
    int tracer = !strcmp(cmd, "envoyer-trace") && argc == 4;
    int traces = !strcmp(cmd, "traces") && argc == 3;
    int effacer = !strcmp(cmd, "supprimer-trace") && argc == 5;
    int vers_polar = !strcmp(cmd, "envoyer-polar") && argc == 3;
    if (!envoyer && !supprimer && !recuperer && !tracer && !traces && !effacer && !vers_polar && strcmp(cmd, "info")) return echec("usage", cmd);
    const char *nom = envoyer ? argv[3] : supprimer || recuperer ? argv[2] : NULL;
    if (nom && !est_ajoutee(nom)) return echec("nom", nom);
    if (tracer) { nom = argv[3]; if (!est_trace(nom)) return echec("nom", nom); }
    if (effacer) {
        nom = argv[3];
        if (!est_trace(nom) || (strcmp(argv[2], "Courses") && strcmp(argv[2], "NewFiles"))) return echec("nom-trace", nom);
    }
    if (vers_polar) { const char *b = strrchr(argv[2], '/'); nom = b ? b + 1 : argv[2]; }

    if (nom) nom = composer(nom);

    LIBMTP_Init();
    LIBMTP_raw_device_t *bruts = NULL;
    int n = 0, choix = -1;
    LIBMTP_error_number_t e = LIBMTP_Detect_Raw_Devices(&bruts, &n);
    if (e == LIBMTP_ERROR_NO_DEVICE_ATTACHED || n == 0) return echec("absente", NULL);
    for (int i = 0; i < n; i++) {
        uint16_t v = bruts[i].device_entry.vendor_id;
        if (v == GARMIN || v == POLAR) { choix = i; break; }
    }
    if (choix < 0) return echec("absente", NULL);
    int polar = bruts[choix].device_entry.vendor_id == POLAR;
    if ((polar && (envoyer || supprimer || recuperer || tracer || traces || effacer)) || (!polar && vers_polar)) return echec("modele", NULL);
    LIBMTP_mtpdevice_t *m = LIBMTP_Open_Raw_Device_Uncached(&bruts[choix]);
    if (!m) return echec("occupee", NULL);

    int rc = 0;
    LIBMTP_file_t *racine = NULL, *liste = NULL;
    if (LIBMTP_Get_Storage(m, LIBMTP_STORAGE_SORTBY_NOTSORTED) != 0 || !m->storage) {
        rc = echec("stockage", NULL); goto fin;
    }
    uint32_t stock = m->storage->id, dossier = 0;
    racine = LIBMTP_Get_Files_And_Folders(m, stock, LIBMTP_FILES_AND_FOLDERS_ROOT);
    for (LIBMTP_file_t *f = racine; f; f = f->next)
        if (f->filetype == LIBMTP_FILETYPE_FOLDER && f->filename && !strcasecmp(f->filename, "GARMIN")) dossier = f->item_id;
    // Polar range ses cartes à la racine du stockage, Garmin dans le dossier GARMIN.
    if (polar) dossier = LIBMTP_FILES_AND_FOLDERS_ROOT;
    if (!dossier) { rc = echec("dossier", NULL); goto fin; }
    liste = LIBMTP_Get_Files_And_Folders(m, stock, dossier);
    if (traces) {
        lister_traces(m, stock, liste, argv[2]);
        printf("FIN\n");
        goto fin;
    }
    if (tracer || effacer) {
        dossier = sous_dossier(liste, tracer ? "NewFiles" : argv[2]);
        if (!dossier) { rc = echec("parcours", NULL); goto fin; }
        liberer(liste);
        liste = LIBMTP_Get_Files_And_Folders(m, stock, dossier);
    }

    if (!strcmp(cmd, "info")) {
        char *modele = LIBMTP_Get_Modelname(m);
        printf("MONTRE\t%s\t%s\t%llu\t%llu\n", polar ? "polar" : "garmin", modele ? modele : polar ? "Polar" : "Garmin",
               (unsigned long long)m->storage->MaxCapacity, (unsigned long long)m->storage->FreeSpaceInBytes);
        free(modele);
        for (LIBMTP_file_t *f = liste; f; f = f->next)
            if (f->filetype != LIBMTP_FILETYPE_FOLDER && (polar ? f->filename != NULL : est_img(f->filename)))
                printf("CARTE\t%s\t%llu\n", f->filename, (unsigned long long)f->filesize);
        printf("FIN\n");
        goto fin;
    }

    LIBMTP_file_t *existant = NULL;
    for (LIBMTP_file_t *f = liste; f; f = f->next)
        if (f->filename && meme_nom(f->filename, nom) && (!existant || strcmp(existant->filename, nom))) existant = f; // le nom exact passe devant

    if (supprimer) {
        // La taille confirme qu'il s'agit bien du fichier montré à l'utilisateur.
        if (!existant || existant->filesize != strtoull(argv[3], NULL, 10)) rc = echec("introuvable", nom);
        else if (LIBMTP_Delete_Object(m, existant->item_id) != 0) rc = echec("suppression", nom);
        else printf("FIN\n");
        goto fin;
    }

    struct stat st;
    if (effacer) {
        char p[4096];
        int n = snprintf(p, sizeof p, "%s.verification", argv[4]);
        if (!existant || existant->filetype == LIBMTP_FILETYPE_FOLDER || n < 0 || (size_t)n >= sizeof p || stat(argv[4], &st) != 0 || (uint64_t)st.st_size != existant->filesize) { rc = echec("change", nom); goto fin; }
        int lu = LIBMTP_Get_File_To_File(m, existant->item_id, p, NULL, NULL) == 0, pareil = lu && identiques(p, argv[4]);
        unlink(p);
        if (!lu) rc = echec("interrompu", nom);
        else if (!pareil) rc = echec("change", nom);
        else if (LIBMTP_Delete_Object(m, existant->item_id) != 0) rc = echec("suppression", nom);
        else printf("FIN\n");
        goto fin;
    }
    if (recuperer) {
        if (!existant) rc = echec("introuvable", nom);
        else if (LIBMTP_Get_File_To_File(m, existant->item_id, argv[3], progression, NULL) != 0) rc = echec("lecture", nom);
        else if (stat(argv[3], &st) != 0 || (uint64_t)st.st_size != existant->filesize) rc = echec("lecture", nom);
        else printf("FIN\n");
        goto fin;
    }
    if (stat(argv[2], &st) != 0 || st.st_size == 0) { rc = echec("fichier", argv[2]); goto fin; }
    if (existant) { rc = echec(tracer ? "existe-trace" : "existe", nom); goto fin; }
    if ((uint64_t)st.st_size + (tracer ? 2000000ULL : 50000000ULL) > m->storage->FreeSpaceInBytes) { rc = echec("place", NULL); goto fin; }

    LIBMTP_file_t *neuf = LIBMTP_new_file_t();
    neuf->filename = strdup(nom);
    neuf->filesize = (uint64_t)st.st_size;
    neuf->filetype = LIBMTP_FILETYPE_UNKNOWN;
    neuf->parent_id = polar ? 0 : dossier;
    neuf->storage_id = stock;
    if (LIBMTP_Send_File_From_File(m, argv[2], neuf, progression, NULL) != 0) {
        rc = echec("envoi", nom);
    } else {
        // Relecture : on ne déclare la réussite que si la montre annonce la bonne taille.
        LIBMTP_file_t *apres = LIBMTP_Get_Files_And_Folders(m, stock, dossier);
        int ok = 0;
        for (LIBMTP_file_t *f = apres; f; f = f->next)
            if (f->filename && meme_nom(f->filename, nom) && f->filesize == (uint64_t)st.st_size) ok = 1;
        liberer(apres);
        if (ok) printf("FIN\n"); else rc = echec("verification", nom);
    }
    LIBMTP_destroy_file_t(neuf);
fin:
    liberer(racine);
    liberer(liste);
    LIBMTP_Release_Device(m);
    free(bruts);
    return rc;
}
