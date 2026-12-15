# Dataverse Upload

## Contexte et objectif
Dans IPA, le coordinateur Swift envoyait directement les sources sélectionnées. Le parcours reprend les fonctions de Dataverse Uploader pour vérifier un lot avant envoi et le récupérer après interruption.

## Parcours et exigences
1. Renseigner la destination, sélectionner les sources et analyser le brouillon en lecture seule.
2. Examiner les volumes, exclusions, doublons et conflits. Seuls les fichiers prêts peuvent partir.
3. Confirmer l’envoi. Suivre la progression, mettre en pause après un fichier ou annuler.
4. Consulter le rapport dans l’historique. Reprendre uniquement les fichiers restants ou en échec avec la même destination et une nouvelle vérification du brouillon.

## Architecture
SwiftUI pilote UploadCoordinator. DataverseClient conserve l’envoi classique et gère les URL S3 numérotées, les ETag, la clôture et l’abandon. Les sessions locales conservent les sources autorisées et les résultats sans clé API ni URL signée.

## Hypothèses et risques
La reprise se fait par fichier. Un fichier modifié nécessite une nouvelle analyse. Deux sources visant le même chemin restent bloquées. Sans empreinte vérifiable, une égalité de chemin et de taille reste indicative et doit être signalée. Ne jamais écraser automatiquement un conflit.

## Question ouverte
La compatibilité des réponses multipart avec chaque déploiement Dataverse reste à valider sur une instance de test autorisée.
