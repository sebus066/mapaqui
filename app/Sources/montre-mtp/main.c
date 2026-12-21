// Liaison USB (MTP) avec la montre. Sortie : une ligne par information, champs séparés par des tabulations.
//   montre-mtp info
//   montre-mtp envoyer <fichier> <nom sur la montre>
//   montre-mtp supprimer <nom sur la montre>
//   montre-mtp envoyer-polar <fichier>      (carte officielle téléchargée depuis Polar Flow)
// Par sécurité, seuls les fichiers « TM_*.img » peuvent être supprimés.
#include <libmtp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

#define PREFIXE "TM_"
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

static int est_a_nous(const char *n) {
    return est_img(n) && strncmp(n, PREFIXE, strlen(PREFIXE)) == 0 && !strchr(n, '/');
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
    if (argc < 2) return echec("usage", "info | envoyer | supprimer");
    const char *cmd = argv[1];
    int envoyer = !strcmp(cmd, "envoyer") && argc == 4;
    int supprimer = !strcmp(cmd, "supprimer") && argc == 3;
    int vers_polar = !strcmp(cmd, "envoyer-polar") && argc == 3;
    if (!envoyer && !supprimer && !vers_polar && strcmp(cmd, "info")) return echec("usage", cmd);
    const char *nom = envoyer ? argv[3] : supprimer ? argv[2] : NULL;
    if (nom && !est_a_nous(nom)) return echec("nom", nom);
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
    if ((polar && (envoyer || supprimer)) || (!polar && vers_polar)) return echec("modele", NULL);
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
        if (!existant) rc = echec("introuvable", nom);
        else if (LIBMTP_Delete_Object(m, existant->item_id) != 0) rc = echec("suppression", nom);
        else printf("FIN\n");
        goto fin;
    }

    struct stat st;
    if (stat(argv[2], &st) != 0 || st.st_size == 0) { rc = echec("fichier", argv[2]); goto fin; }
    if (existant) { rc = echec("existe", nom); goto fin; }
    if ((uint64_t)st.st_size + 50000000ULL > m->storage->FreeSpaceInBytes) { rc = echec("place", NULL); goto fin; }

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
