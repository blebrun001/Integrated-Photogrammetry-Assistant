# Audit UX d’Integrated Photogrammetry Assistant
15 décembre 2026 · Application macOS · Cohérence de l’interface et des parcours

## Décision proposée

Conserver la navigation libre et organiser le parcours autour du **modèle actif**. L'utilisateur doit pouvoir identifier le fichier ouvert, ce qui a changé et la copie qu’il s’apprête à transmettre. Aujourd’hui, cette distinction disparaît précisément après l’export.

| Photos | Reconstruction | Modèle 3D | Export | Outils |
| --- | --- | --- | --- | --- |
| Importer et trier | Produire un modèle temporaire | Ouvrir, inspecter, calibrer, orienter, illustrer | Créer une copie et la retrouver | Préparer les fichiers et le dépôt |

Deux entrées à conserver dès le lancement, **Ajouter des photos** et **Ouvrir un modèle 3D**. Dans Modèle 3D, proposer **Calibrer par distance** et **Calibrer par marqueurs QR** au même niveau. L’utilisateur peut aussi passer directement à l’export. Montrer le prérequis OBJ et texture pour les QR dès le choix du format de reconstruction.

## Priorité 1 · Éviter la confusion de fichiers

### 1. L’export et le dépôt ne désignent plus le même fichier

**Reproduit.** Ouverture de `specimen.obj`, export GLB, création vérifiée de `specimen-edited.glb`. L’écran affiche « Model saved. » sous le nom de l’OBJ. Dans Tools → Dataverse Upload, la suggestion est « Add specimen.obj ». Au retour dans Export, le sélecteur indique OBJ et le message de succès persiste. Aucun fichier n’est ajouté automatiquement.

**Risque.** L’utilisateur qui vient de préparer une copie pour publication peut sélectionner l’original en pensant retrouver le résultat. Un export dans le même format rend la distinction encore plus difficile.

**Correction.** Conserver la source ouverte. Afficher séparément « Modèle ouvert · specimen.obj » et « Dernier export · specimen-edited.glb », avec « Afficher dans le Finder » et « Ajouter à Dataverse ». Mémoriser le format pour ce modèle. Dans Dataverse, distinguer la copie de la source et laisser le choix explicite. Pour un OBJ avec fichiers associés, présenter la liste du lot avant ajout.

**Recette.** Après un aller-retour par Outils, le format et le nom du résultat restent visibles. Un export annulé ne remplace pas le dernier succès. Après une nouvelle modification, signaler que la copie est antérieure. Ouvrir un autre modèle retire la suggestion précédente.

Repères dans le code · [Suggestion et format](IPA/General/UI/MainView.swift#L168) · [Enregistrement](IPA/Modules/3D%20creation/Viewer/ViewerViewModel.swift#L203) · [Ajout Dataverse](IPA/Modules/Dataset%20preparation/Dataverse%20Upload/UI/DataverseUploadView.swift#L237)

### 2. Deux écrans emploient « Export format » pour des décisions différentes

**Observé et confirmé dans le code.** Reconstruction propose USDZ ou OBJ et écrit dans un dossier temporaire. Export propose sept formats. Même après ouverture d’un OBJ externe, Export affiche « Reconstruction is temporary ». L’avertissement sur l’échelle non vérifiée apparaît lors de la conversion GLB, après le clic.

**Correction.** Employer « Format de reconstruction » puis « Format du fichier à enregistrer ». Préciser près de USDZ que la calibration QR requiert un OBJ texturé. Afficher l’origine réelle dans la visionneuse et l’export, avec un état « Temporaire · à enregistrer » réservé aux reconstructions. Afficher « Échelle non vérifiée » près du modèle avant le clic et conserver la confirmation à l’export.

**Recette.** Un OBJ externe ne déclenche aucun avertissement de reconstruction temporaire. Après reconstruction, le besoin d’enregistrer reste visible dès l’arrivée sur le modèle.

Repères · [Format et dossier temporaire](IPA/Modules/3D%20creation/Photogrammetry/PhotogrammetryTabView.swift#L49) · [Texte de l’export](IPA/General/UI/MainView.swift#L246)

## Priorité 2 · Rendre l’étape suivante évidente

### 3. « Manual Scaling » cache la visionneuse et la calibration

**Reproduit.** Pour ouvrir un modèle, il faut choisir Manual Scaling. L’écran démarre sur « Orbit camera ». L’action annoncée par l’onglet se trouve dans Interaction → Calibrate. L’illustration et l’orientation sont visibles avant la calibration. À vide, Export renvoie vers un « viewer » absent de la barre. Le code ramène aussi dans Manual Scaling après une calibration automatique réussie.

**Correction.** Renommer cet espace « Modèle 3D ». Associer à « Non calibré » une action « Calibrer… » et les deux méthodes. Conserver l’instruction de sélection des deux points et le compteur 0/2, très clairs une fois la commande trouvée. Dans Export vide, donner directement accès à « Ouvrir un modèle… ».

**Recette.** Depuis une session vide, ouvrir un GLB sans passer par les photos. Trouver la calibration manuelle sans explorer les modes de caméra. Après une calibration QR, voir la méthode et le résultat dans le même espace.

Repères · [Navigation et retour](IPA/General/UI/MainView.swift#L176) · [Inspecteur](IPA/Modules/3D%20creation/Viewer/ViewerTabView.swift#L96)

### 4. Dans Auto Scale, l’action la plus visible est déjà accomplie

**Reproduit avec un OBJ sans texture.** Le chemin de l’OBJ est renseigné. « Select OBJ File » reste le seul bouton bleu. « Select Texture » est discret et la détection est grisée. L’écran demande déjà de sélectionner une cible détectée et propose une mesure manuelle. Les commandes de création et d’écrasement apparaissent avant tout résultat.

**Correction.** Afficher le nom de l’OBJ et une action secondaire « Changer… ». Mettre en avant successivement « Choisir la texture », « Détecter les marqueurs », « Valider la cible » puis « Créer une copie à l’échelle ». Placer la saisie manuelle dans une option de secours. Conserver la confirmation d’écrasement. Relier la préparation des marqueurs dans Outils à une courte explication avant la prise de vues.

**Recette.** Avec et sans texture détectée automatiquement, un seul bouton principal indique la prochaine action disponible. En cas d’échec, proposer une autre texture ou la calibration par distance.

Repère · [Sections et conditions d’activation](IPA/Modules/3D%20creation/Auto%20scale/AutoScaleTabView.swift#L17)

### 5. La fin du tri donne peu d’indications sur la reconstruction

**Reproduit.** Avec une seule image, « Analysis complete. » apparaît en bas. Reconstruction devient accessible et « Start » est actif. Le compteur est à l’autre bout de la fenêtre. La disponibilité du bouton peut être comprise comme une validation de la série. Pendant une analyse, le code permet aussi d’entrer dans Reconstruction tout en bloquant Start.

**Correction.** Séparer fin d’analyse et aptitude à reconstruire. Pour une image seule, expliquer qu’il faut plusieurs vues du même sujet et proposer « Ajouter des photos ». Pour une série, rapprocher le nombre retenu et « Configurer la reconstruction ». Pendant l’analyse, indiquer pourquoi le démarrage attend. Conserver les filtres et les choix manuels préservés lors du changement de tolérance.

**Recette.** Vérifier les états zéro sélection, une seule image, analyse en cours et série prête. L’utilisateur identifie la prochaine action dans chaque cas, sans avoir à tester les onglets.

Repères · [Tri](IPA/General/UI/PhotoReview.swift#L24) · [Sélection manuelle](IPA/General/Logic/PhotoSession.swift#L115) · [Démarrage](IPA/Modules/3D%20creation/Photogrammetry/PhotogrammetryTabView.swift#L102)

## Priorité 3 · Harmoniser les repères visuels

| Élément | Constat à 1 600 × 754 | Règle proposée |
| --- | --- | --- |
| Largeur | Reconstruction et Export sont centrés. Dans Auto Scale, les blocs commencent à gauche et leurs bords droits varient fortement. | Réutiliser la colonne centrée pour les réglages. Garder la pleine largeur pour la grille, la 3D et les aperçus. |
| Action principale | Start est en pied à gauche, Export dans une section, Select OBJ File en haut. | Dans les formulaires longs, garder une barre d’action avec le résumé utile. Dans les formulaires courts, placer le bouton juste après les choix. |
| Retours | « Model loaded. » apparaît dans le bandeau et en bas de la scène, puis sous Export. | Réserver le bandeau au fichier et à son état. Afficher un seul retour local par action, avec le nom du résultat. |
| Vocabulaire anglais | Photos Import, Manual Scaling, Auto Scale et Export mélangent objets et actions. GLB est décrit par « glTF » uniquement. | Employer Photos, Reconstruction, 3D Model, Export, Tools. Décrire GLB comme « GLB · binary glTF » et préciser ce que contiendra le fichier. |
| Outils | La barre latérale place l’impression des marqueurs après Dataverse. Le passage depuis le README transmet le DOI renseigné. | Regrouper par moment d’usage, de la préparation de la prise de vues au dépôt. Conserver le transfert du DOI et afficher les fichiers qui restent à ajouter. |

**À préserver** · La barre stable et l’onglet actif souligné, les zones de dépôt, le compteur de sélection, la possibilité d’utiliser les outils indépendamment et les avertissements avant conversion ou écrasement.

## Méthode et limites

Audit heuristique avec ui-ux-pro-max, inspection du code SwiftUI et essai de la version de travail compilée sur macOS en anglais, mode sombre. Essais sur une image de test et un OBJ synthétique sans texture. Conversion GLB réalisée et présence du fichier vérifiée. Le passage automatique après calcul, le transfert du DOI et certains états vides ont été examinés dans le code. Aucun calcul photogrammétrique complet, aucune détection QR réelle, aucun envoi Dataverse. Les autres langues, le mode clair, les petites fenêtres, VoiceOver et les commandes clavier sont hors de l’essai. Les priorités reflètent le risque estimé pour le parcours, sans mesure auprès d’utilisateurs.
