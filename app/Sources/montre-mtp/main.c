// Liaison USB (MTP) avec la montre. Sortie : une ligne par information, champs séparés par des tabulations.
//   montre-mtp info
//   montre-mtp envoyer <fichier> <nom sur la montre>
//   montre-mtp supprimer <nom sur la montre> <taille attendue>
//   montre-mtp recuperer <nom sur la montre> <fichier à créer>
//   montre-mtp envoyer-trace <fichier> <nom.fit>   (parcours, déposé dans GARMIN/NewFiles : l'appareil le range lui-même)
//   montre-mtp envoyer-polar <fichier>      (carte officielle téléchargée depuis Polar Flow)
// Par sécurité, seules les cartes « .img » ajoutées peuvent être touchées, jamais les fonds livrés par Garmin.
// Les parcours ne sont qu'ajoutés : aucun fichier de l'appareil n'est remplacé ni supprimé.
#include <ctype.h>
#include <libmtp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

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

static void liberer(LIBMTP_file_t *f) {
    while (f) { LIBMTP_file_t *s = f->next; LIBMTP_destroy_file_t(f); f = s; }
}

int main(int argc, char **argv) {
    if (argc < 2) return echec("usage", "info | envoyer | supprimer | recuperer");
    const char *cmd = argv[1];
    int envoyer = !strcmp(cmd, "envoyer") && argc == 4;
    int supprimer = !strcmp(cmd, "supprimer") && argc == 4;
    int recuperer = !strcmp(cmd, "recuperer") && argc == 4;
    int tracer = !strcmp(cmd, "envoyer-trace") && argc == 4;
    int vers_polar = !strcmp(cmd, "envoyer-polar") && argc == 3;
    if (!envoyer && !supprimer && !recuperer && !tracer && !vers_polar && strcmp(cmd, "info")) return echec("usage", cmd);
    const char *nom = envoyer ? argv[3] : supprimer || recuperer ? argv[2] : NULL;
    if (nom && !est_ajoutee(nom)) return echec("nom", nom);
    if (tracer) { nom = argv[3]; if (!est_trace(nom)) return echec("nom", nom); }
    if (vers_polar) { const char *b = strrchr(argv[2], '/'); nom = b ? b + 1 : argv[2]; }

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
    if ((polar && (envoyer || supprimer || recuperer || tracer)) || (!polar && vers_polar)) return echec("modele", NULL);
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
    if (tracer) {
        dossier = sous_dossier(liste, "NewFiles");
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
        if (f->filename && !strcasecmp(f->filename, nom)) existant = f;

    if (supprimer) {
        // La taille confirme qu'il s'agit bien du fichier montré à l'utilisateur.
        if (!existant || existant->filesize != strtoull(argv[3], NULL, 10)) rc = echec("introuvable", nom);
        else if (LIBMTP_Delete_Object(m, existant->item_id) != 0) rc = echec("suppression", nom);
        else printf("FIN\n");
        goto fin;
    }

    struct stat st;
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
            if (f->filename && !strcasecmp(f->filename, nom) && f->filesize == (uint64_t)st.st_size) ok = 1;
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
