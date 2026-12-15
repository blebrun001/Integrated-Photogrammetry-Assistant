# Suivi de l’audit de release · 15 décembre 2026

Une archive candidate non signée et non notariée a été construite dans `build/2.2.0-audit-fixed/`. Son empreinte SHA-256 et son contenu ZIP ont été vérifiés ; le Viewer intégré correspond aux sources courantes. L’ancienne archive dans `build/2.2.0/` ne contient pas les dernières modifications.

Le renommage OBJ vérifie les collisions et conserve une sauvegarde à côté du dossier. Les lignes de géométrie restent intactes et les références de textures ambiguës sont refusées. Le Viewer demande confirmation avant de remplacer un modèle modifié. Les dépendances glTF chargées et les chemins relatifs des fichiers suggérés pour Dataverse sont conservés. Une commande déplace les reconstructions temporaires à la corbeille sans toucher au modèle ouvert. Les principaux états et messages de Dataverse sont traduits en français, espagnol et catalan.

La compilation Release inclut arm64 et x86_64. Les 41 tests Swift, le Viewer dans Chrome et les simulations Dataverse ont réussi. La reconstruction OBJ à partir des 166 photos du jeu bone2_TEST et l’ouverture du modèle réel ont également réussi (317 secondes pour la reconstruction). L’exécution XCUITest a échoué avant l’initialisation du lanceur. La validation d’un envoi vers un serveur Dataverse réel a été mise de côté à la demande de l’utilisateur. La signature Developer ID et la notarisation ne sont pas configurées. Le dépôt possède des modifications locales et reste en avance d’un commit sur `origin/main` ; aucune publication ni synchronisation n’a été effectuée.

---

# IPA 2.2.0 · recette locale du 14 décembre 2026

Application universelle installée dans `~/Applications/IPA 2.2.0/`. La version 2.1 reste disponible. L’archive, l’empreinte SHA‑256, les quatre planches A4 et la capture française du Viewer se trouvent dans `build/2.2.0/`. Le ZIP contient l’application seule.

## Résultats

- **Reconstruction réelle.** Sur `Specimen_TEST/bone2_TEST`, import de 167 photos, exclusion de la première et reconstruction de 166 images par RealityKit en mode aperçu. Sortie OBJ, JPEG de qualité 0,9 retrouvé par le lien OBJ–MTL et ouverture du modèle dans WebKit. Durée totale du test de 332,43 s. Les originaux et la collection sont intacts.
- **Navigation.** Rendu natif des écrans Photos, Viewer et Outils avec aperçu de la planche. Le test pilote les états SwiftUI dans une fenêtre hébergée et compare les rendus. Il ne valide pas les clics ni les boîtes de dialogue système. XCUITest reste bloqué à l’initialisation par LocalAuthentication −4.
- **Viewer.** Le test Chrome couvre les sept formats et cinq types de documents, les mesures, le calcul du facteur moyen, la restauration des références après annulation, le rétablissement, les séparateurs décimaux et l’absence de dimensions physiques avant calibration. Les essais sur l’OBJ osseux ont couvert les quatre langues, à 450, 680 et 1 100 pixels de largeur. La capture provient du Viewer chargé dans Chrome. Tests WebKit supplémentaires de récupération après échec, réouverture et libération du modèle.
- **Photos.** Contrôle des choix manuels, du recalcul des indicateurs en mémoire, des doublons, des fichiers illisibles, de l’annulation de la sélection et de l’effacement pendant une analyse. La liste peut être vidée sans supprimer les fichiers.

## Repères et précision numérique

`WorkspaceTests.testMarkerSheetToScaledOBJ` génère une page A4 par taille, la rasterise à 2 100 × 2 970 pixels et détecte les symboles Micro QR. Chaque coin est projeté sur un rectangle OBJ de 10,5 × 14,85 unités. Le facteur attendu est 2. Le test vérifie chaque détection du symbole « 1 » et applique la première mesure de chaque série à une nouvelle copie de l’OBJ. Les pourcentages ci-dessous sont les écarts relatifs maximaux du facteur, arrondis à deux décimales. Chaque planche porte vingt repères.

| Côté | Auto | Erreur maximale | Tuiles | Erreur maximale |
| --- | ---: | ---: | ---: | ---: |
| 0,5 cm | 16 | 1,23 % | 20 | 1,32 % |
| 1 cm | 18 | 0,74 % | 20 | 0,74 % |
| 2 cm | 19 | 0,35 % | 20 | 0,30 % |
| 3 cm | 20 | 0,23 % | 20 | 0,23 % |

Les symboles codent tous la même valeur. La taille choisie dans l’outil d’impression est proposée dans Auto Scale pendant la session. Confirmer le côté mesuré sur le tirage avant d’appliquer le facteur. Les coins sont affinés sur les bords contrastés après regroupement des détections. En l’absence de contraste suffisant, le logiciel garde l’estimation Vision. Le mode par tuiles ajoute une seconde grille sur les grandes textures. Pour les deux modes réunis, le test complet a duré 2,88 s sur cette machine. La superposition de surfaces UV distinctes au même repère provoque désormais un refus explicite.

## Contrôle de livraison et suite

25 tests natifs réussis hors reconstruction, plus le test OBJ réel exécuté séparément. Compilation Release universelle avec Xcode beta sur macOS 27.2.1, vérification de signature ad hoc avant et après extraction, contrôle de l’archive ZIP et des empreintes, démarrage de l’application installée. Les tests natifs ont utilisé des identifiants de bundle de test isolés pour préserver la session ouverte de la 2.1.

Ces résultats ne mesurent pas la précision d’une imprimante ou d’une reconstruction physique. Brice pourra contrôler la règle de 10 cm et le côté noir sur un tirage A4 à 100 %, puis comparer une mesure indépendante sur un objet connu. Côté développement, restent l’exécution sur macOS 15.2 et sur Intel, les dialogues système en session interactive et la qualification de la diffusion. Aucune publication ou notarisation effectuée.

---

## Historique 2.1.0 · recette locale du 14 décembre 2026

La version candidate universelle (arm64 et x86_64) se trouve dans `~/Applications/IPA 2.1.0/`. Le dossier `build/2.1.0/` contient le ZIP, son empreinte SHA-256 et une capture locale du Viewer. Le dossier Documents synchronisé ajoute un attribut FinderInfo qui perturbe la vérification de signature d’une application décompressée. Seule l’application figure dans le ZIP. La signature ad hoc a été contrôlée avec `codesign --verify --deep --strict` avant et après extraction. Aucune publication, signature Developer ID ou notarisation.

## Inventaire de référence et couverture

Inventaire réalisé depuis la version 1 (commit `a94e3de`, entrées de `MainView` et vues associées). La V2 de départ est sur `exp` au commit `ad05deb` avec des modifications locales du Viewer.

| Périmètre | Fonction actuelle et contrôle |
| --- | --- |
| Photogrammetry | Sélection d’un objet, réglages visibles, destination au lancement, journal et ouverture automatique. Essai réel du moteur en aperçu USDZ et ouverture dans WebKit. |
| Viewer et OBJ Scaling | Viewer intégré en pleine largeur ou latéral. Mesure, références modifiables, facteur moyen, annulation, deux modes de rotation. Test WebKit sur un OBJ texturé de 36 941 sommets. Les valeurs d’essai ne constituent pas une calibration scientifique de cet objet. |
| Auto Scale | Repère Micro QR, mesure UV et mise à l’échelle. Tests du PDF A4, de la détection sur rendu numérique, des sommets et normales, de la copie et du remplacement sur fichiers temporaires. Vérification du lien OBJ–MTL–texture dans un dossier partagé. |
| OBJ Renamer, Folder Structure, Bone Folder, README Generator, Dataverse Upload | Les cinq outils restent dans Tools avec la recherche UBERON et l’impression QR. Tests du cœur Dataverse hors ligne. Aucune mise en ligne ni opération de masse sur les archives. |
| Revue des photos | Import asynchrone, analyse par lots de quatre, filtres, choix manuels et rejet des fichiers illisibles. Tests de doublons, reprise, session vierge et rendu natif de huit vignettes à 920 × 650. |
| Échanges 3D et documents 2D | Test Chrome sur maillage synthétique des sept formats et cinq types de documents. Dimensions, textures compatibles testées, barre en cm, absence de mesure sans calibration, aperçu 2400 px, annulation de l’enregistrement et récupération après un fichier absent. Largeurs de 450, 680 et 1100 px. |

## Essais reproductibles

Sur macOS 27.2.1, Xcode beta, Apple Silicon. Les tests utilisent des répertoires temporaires, sans modifier la collection. Les deux variables facultatives du README activent les essais réels de `WorkspaceTests`. Le jeu `Specimen_TEST/bone2_TEST` contient 167 photos. L’essai exclut la première, reconstruit les 166 autres, vérifie le fichier et charge le résultat. Deux exécutions ont réussi, en 333,551 s puis 321,973 s, analyse et chargement compris selon la version du test. La seconde passe de 18 tests incluait la reconstruction. Un essai avec une photo sur trois (55 entrées après exclusion) a échoué pendant l’alignement RealityKit. La cause exacte reste inconnue.

La dernière passe native hors reconstruction a réussi sur 18 tests, dont le rendu SwiftUI et le modèle réel. Le scénario de `ViewerKit/viewer.test.cjs` est passé après régénération du bundle. La capture `Viewer.png` provient du Viewer livré, chargé dans Chrome avec l’OBJ réel.

## Limites de validation

- Le lanceur XCUITest a échoué avant les scénarios avec LocalAuthentication −4. Le rendu SwiftUI et les interactions WebKit sont testés séparément. La navigation complète et les panneaux système d’ouverture et d’enregistrement restent à valider en session interactive.
- L’essai physique nécessite un tirage à 100 %, une mesure du côté et une nouvelle prise de vues sur objet de dimensions connues. Le rendu PDF seul ne valide pas l’imprimante.
- Le minimum déclaré et compilé est macOS 15.2. L’exécution sur ce système et sur Intel reste à vérifier. Les tests ne couvrent pas tous les matériaux ni toutes les variantes de fichiers.

## Audit initial conservé pour historique

### Status Report

### Summary
- Audited on 2026-12-14 against `CADRAGE_V2.md`, the validated V2 specification; no root `BRIEF.md` exists.
- V2 features are substantially implemented on branch `exp` (HEAD `ad05deb`, 2026-11-24). Readiness for distribution is not established.
- Native unit tests and the synthetic Viewer test pass; real-photo reconstruction, physical marker printing and macOS 15.2 compatibility remain unverified.
- Full native UI test run did not finish and was interrupted; its outcome is unknown.

### Done
- Single-object photo review, reconstruction configuration, embedded Viewer, manual and automatic scaling, and standalone tools have implementations.
- Viewer source includes 3D exchange across the seven specified formats and 2D illustration exports.
- README and deployment target specify macOS 15.2.

### Not Done
- A complete acceptance test against the V2 specification and a regression inventory against the previous version have not been established by this audit.
- Physical print validation and a confirmed V2 release or distribution remain outstanding.

### Working
- Native unit suite passed on macOS 27.2.1 using Xcode beta, including local OBJ loading, marker PDF sizing and recognition, scaling geometry and Dataverse core tests. The real-photo reconstruction test was skipped because no fixture was supplied.
- Viewer browser test passed using Chrome: a synthetic textured model covered seven format round trips, dimensions, manual scaling and undo, rotations, and generated illustration scale bars.

### Not Working
- No application defect established by the checks performed.

### Unknown / Not Verifiable
- Full real-object workflow, automatic scaling with a physically printed marker, and conversion behavior with representative archaeological models.
- Native UI test outcomes, macOS 15.2 execution, full regression coverage, and V2 availability to users.
- Synthetic Viewer tests do not establish preservation of every material, texture or format feature.

### Evidence (Files/Functions)
- `CADRAGE_V2.md`, `README.md`, `IPA/General/UI/MainView.swift`: scope and workspace.
- `IPA/General/Logic/PhotoSession.swift`, `IPA/Modules/3D creation/Photogrammetry/PhotogrammetryManager.swift`: photo session and reconstruction.
- `IPA/Modules/3D creation/Viewer/ViewerViewModel.swift`, `ViewerKit/formats.js`, `ViewerKit/illustration.js`: Viewer, exchange and illustrations.
- `IPATests/WorkspaceTests.swift`, `IPATests/AutoScaleCoreTests.swift`, `IPATests/DataverseUploadCoreTests.swift`, `ViewerKit/viewer.test.cjs`: test coverage and limitations.
- `IPAUITests/IPAUITests.swift`: UI tests exist, but the full run was interrupted before completion.

### Recommended Next Actions
- Run the full workflow on a representative photo set, with a printed marker and calibrated model; record results and defects.
- Complete UI and regression tests, then test on macOS 15.2.
- Verify release/distribution status and update the project phase once acceptance evidence is available.
