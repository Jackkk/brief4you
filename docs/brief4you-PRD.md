# Brief4you — Document d'exigences produit (PRD)

**Statut :** version de travail à valider  
**Date :** 20 décembre 2026  
**Périmètre :** application web, application iPhone et extension Chrome  
**Document complémentaire :** [architecture et contexte de développement](brief4you-architecture-handoff.md)

Ce PRD décrit le produit et les attentes connues à partir des échanges et de l'état du projet au 20 décembre 2026. Il sert de point de départ à une nouvelle conversation avec une IA ou à une équipe de développement. Il ne constitue pas une nouvelle validation des fonctionnalités en production. Les objectifs chiffrés, priorités et décisions non confirmés sont signalés comme tels.

## 1. Vision et problème

### Vision

Brief4you aide une personne à retrouver et comprendre plus facilement les vidéos YouTube et les documents PDF qu'elle souhaite conserver. Elle peut les enregistrer depuis le web, son iPhone ou Chrome, consulter une analyse en français ou en anglais, les organiser en projets et en créer un podcast.

### Problème à résoudre

Les contenus utiles sont dispersés entre des onglets, des liens et des fichiers. Les parcourir à nouveau prend du temps et il peut être difficile d'en retrouver les points importants. Brief4you rassemble ces contenus et propose des résumés, des chapitres vidéo et un format audio.

### Objectifs produit

- Réduire les étapes nécessaires pour sauvegarder une vidéo ou un PDF.
- Donner rapidement accès au résumé, aux idées principales et à la conclusion ou aux autres sections configurées.
- Faciliter la navigation dans les vidéos grâce à des chapitres horodatés.
- Permettre l'organisation en projets et la création de podcasts à partir de plusieurs contenus.
- Retrouver la même bibliothèque depuis les interfaces connectées au même compte.

**Mesures de succès et valeurs cibles :** à définir. Aucun objectif chiffré d'adoption, de qualité ou de temps de réponse n'a été validé.

## 2. Utilisateurs et contextes d'utilisation

| Profil | Besoin principal | Contexte |
|---|---|---|
| Utilisateur connecté | Sauvegarder, comprendre et organiser ses contenus | Web, iPhone ou Chrome |
| Administrateur | Configurer les prompts et certains paramètres communs | Interface d'administration |
| Personne non connectée | Comprendre le service et se connecter | Écran de connexion |

Ces profils décrivent des rôles observés ; ils ne supposent ni cible commerciale, ni segment de marché validé.

## 3. Périmètre et état

| Domaine | Périmètre connu | État actuel |
|---|---|---|
| Web et API | `Library · Feeds · Projects · Podcasts`, analyse, PDF, chat, partage, administration, suppression de compte | Déployé sur Render (`Jackkk/links-app`) ; système de design **Brief Ribbon** (`DESIGN.md`), **Logo B**, thème clair/sombre, cartes podcast violet foncé, infobulles instantanées |
| iPhone | Application SwiftUI, barre d'onglets native en bas (`Library · Feeds · Projects · Podcasts`), partage iOS, lecteurs, projets, podcasts, suppression de compte | Poussé sur `Jackkk/MyTestApp` ; **Logo B**, carte `Private Podcast Feed` violet foncé, sortie de débogage retirée de l'extension de partage |
| Extension Chrome | Panneau latéral, sauvegarde (pilotée par la règle admin d'analyse automatique), chapitres, projets, podcasts, flux, PDF local | Code construit et zippé (`frontend/public/downloads/brief4you-chrome-extension.zip`) avec **Logo B** et vue page web simplifiée (`More options`) |
| Fournisseurs réels | Transcription, IA et stockage des PDF | Tests automatisés avec simulations ; les scénarios réels correspondants restent à vérifier |

Le fonctionnement courant et les points non vérifiés sont détaillés dans le document d'architecture. Le code et l'état du déploiement doivent être revérifiés avant toute modification.

### Hors périmètre confirmé pour l'instant

- Téléchargement ou extraction du flux vidéo YouTube : le lecteur officiel YouTube est utilisé.
- Une publication sur le Chrome Web Store ou l'App Store n'est pas considérée comme acquise.
- Le contrôle de la page courante du lecteur PDF intégré à Chrome n'est pas disponible dans le fonctionnement décrit.

## 4. Parcours utilisateur principaux

### 4.1 Enregistrer et comprendre une vidéo

1. L'utilisateur se connecte et choisit sa langue de profil : français ou anglais.
2. Il enregistre une URL YouTube depuis le web, le partage iOS ou l'extension Chrome.
3. La vidéo apparaît dans sa bibliothèque avec son analyse lorsqu'elle est disponible.
4. Les chapitres sont préparés après l'analyse initiale, dans la langue du profil, à partir de chapitres valides du créateur ou de la transcription horodatée.
5. L'utilisateur ouvre le lecteur et sélectionne un chapitre pour accéder au moment correspondant.

### 4.2 Enregistrer et lire un PDF

1. L'utilisateur importe un fichier local ou indique une URL de PDF publique.
2. Le document est enregistré dans sa bibliothèque privée et peut être analysé.
3. L'utilisateur consulte les sections de l'analyse ou ouvre le document dans le lecteur.
4. Pour un PDF nécessitant une connexion, l'extension demande une confirmation avant de récupérer et d'envoyer le fichier.

### 4.3 Organiser et écouter

1. L'utilisateur crée des projets et y associe des vidéos ou PDF de sa bibliothèque.
2. Il peut demander une synthèse combinée d'un projet.
3. Il choisit des contenus, éventuellement issus de plusieurs projets, pour la liste de création de podcast.
4. Il sélectionne les paramètres du podcast, lance sa création, suit son avancement et écoute le résultat.

## 5. Exigences fonctionnelles et critères d'acceptation

Les critères ci-dessous expriment le comportement attendu, pas une preuve que chaque parcours a été testé en conditions réelles.

### Compte, langue et droits

**FR-01 — Connexion.** L'utilisateur peut se connecter avec son compte Google et se déconnecter. Les contenus de bibliothèque, projets, PDF et podcasts sont associés au compte concerné.

**Acceptation :** après connexion, la bibliothèque du compte est affichée ; un autre compte ne peut pas accéder aux éléments privés qui ne lui appartiennent pas.

**FR-02 — Langue.** L'utilisateur choisit le français ou l'anglais dans son profil. Les nouvelles analyses et les chapitres sont demandés dans cette langue ; l'interface prend en compte la préférence.

**Acceptation :** une nouvelle analyse demandée après changement de langue utilise la nouvelle préférence. Les contenus déjà créés ne sont pas supposés être tous retraduits automatiquement.

**FR-03 — Administration.** Les fonctions d'administration, notamment la modification des prompts et paramètres communs, sont réservées aux administrateurs.

**Acceptation :** une modification réservée à l'administration est refusée pour un compte non administrateur.

### Bibliothèque et projets

**FR-04 — Bibliothèque.** L'utilisateur peut enregistrer, retrouver et supprimer ses liens, vidéos et PDF. Une vidéo YouTube déjà enregistrée par cet utilisateur est reconnue même si son URL utilise une autre forme prise en charge.

**Acceptation :** ajouter à nouveau la même vidéo ne crée pas une nouvelle entrée vidéo dans la bibliothèque de cet utilisateur.

**FR-05 — Présentation.** La bibliothèque propose des vues liste, liste avec petites vignettes et galerie à grandes vignettes. Les tailles par défaut des vignettes sont configurables par l'administrateur.

**Acceptation :** l'utilisateur peut changer de vue ; une vidéo sans vignette connue reste identifiable grâce à un visuel de remplacement.

**FR-06 — Projets.** L'utilisateur peut créer, renommer et supprimer ses projets, et associer un contenu à plusieurs projets. Supprimer un projet ne doit pas supprimer les contenus de la bibliothèque.

**Acceptation :** un contenu peut appartenir à deux projets ; après suppression d'un des projets, il reste dans la bibliothèque et dans l'autre projet.

**FR-07 — Synthèse de projet.** L'utilisateur peut demander une synthèse combinée à partir des contenus éligibles d'un projet.

**Acceptation :** la synthèse est rattachée au projet et les erreurs ou données indisponibles sont communiquées à l'utilisateur.

### Analyse et lecture vidéo

**FR-08 — Analyse.** Pour une vidéo disposant des données nécessaires, Brief4you récupère sa transcription et produit les sections actives, notamment résumé, idées principales et conclusion selon les prompts configurés.

**Acceptation :** les sections retournées sont consultables ; si l'analyse échoue ou atteint une limite, l'utilisateur voit une erreur plutôt qu'un faux résultat.

**FR-09 — Réutilisation.** Une analyse vidéo existante peut être réutilisée entre utilisateurs pour la même vidéo, langue et configuration de prompts applicable.

**Acceptation :** la réutilisation n'ajoute pas la vidéo à la bibliothèque d'une autre personne sans son action ; supprimer une entrée personnelle ne doit pas supprimer l'analyse partagée.

**FR-10 — Chapitres.** Les chapitres sont préparés après la première analyse. Les chapitres valides du créateur sont privilégiés ; à défaut, l'IA peut proposer des chapitres à partir des horodatages de transcription disponibles. Les titres doivent correspondre à la langue demandée lorsque possible.

**Acceptation :** un chapitre affiché est associé à un temps exploitable ; l'interface gère les états en cours, disponible, indisponible et erreur. Aucun horodatage ne doit être inventé en l'absence de données fiables.

**FR-11 — Lecture.** Une action de lecture ouvre le lecteur YouTube officiel ; sélectionner un chapitre cherche à rejoindre son horodatage. Si l'intégration YouTube est bloquée, l'utilisateur dispose d'une possibilité d'ouvrir YouTube.

**Acceptation :** sur une vidéo intégrable et disponible, un chapitre sélectionné positionne le lecteur au temps correspondant.

### PDF

**FR-12 — Import et lecture PDF.** L'utilisateur peut importer un PDF local ou public, l'associer à ses projets, le consulter et demander son analyse. Le fichier et l'analyse sont privés à son compte.

**Acceptation :** un PDF importé peut être retrouvé dans la bibliothèque et ouvert par son propriétaire ; un autre compte ne peut pas le récupérer.

**FR-13 — PDF protégés dans Chrome.** Si un PDF nécessite la session du navigateur, demander une confirmation explicite pour chaque document avant de le récupérer avec cette session et de l'envoyer à Brief4you.

**Acceptation :** sans confirmation, le fichier protégé n'est pas téléchargé avec les cookies du navigateur ni envoyé au service.

**FR-14 — Limites et contenu scanné.** Le traitement respecte les limites configurées de taille et de nombre de pages. Un document scanné peut nécessiter un traitement visuel ; les pages non couvertes ou les restrictions doivent être indiquées.

**Acceptation :** un fichier non pris en charge ou trop volumineux produit une erreur compréhensible ; l'analyse ne doit pas présenter comme lu un contenu non couvert.

### Podcasts

**FR-15 — Sélection.** L'utilisateur peut ajouter des vidéos et PDF de plusieurs projets à une liste de création de podcast. Les éléments de cette liste sont présélectionnés dans le menu Podcast de l'application web.

**Acceptation :** deux contenus personnels issus de projets différents peuvent figurer dans la sélection ; un contenu d'un autre utilisateur est refusé.

**FR-16 — Création et écoute.** L'utilisateur peut demander une estimation puis créer un podcast en choisissant les options proposées, notamment langue, durée, style et fournisseur vocal. Il peut suivre son état et écouter le résultat.

**Acceptation :** le podcast passe par des états de traitement visibles et, une fois terminé, son audio est accessible à son propriétaire.

**FR-17 — Reprise et coûts.** Les limites de coût et les erreurs de génération doivent être explicites. Une nouvelle tentative susceptible d'être facturée à nouveau exige une confirmation.

**Acceptation :** en cas de facturation incertaine, aucune nouvelle tentative facturable n'est lancée sans confirmation de l'utilisateur.

### Extension Chrome

**FR-18 — Panneau latéral.** Cliquer sur l'icône Brief4you ouvre un panneau latéral adapté à l'onglet actif. Si l'utilisateur n'est pas connecté, le panneau propose la connexion.

**FR-19 — Sauvegarde automatique.** Lorsqu'un utilisateur connecté ouvre le panneau sur une vidéo YouTube ou un PDF reconnus, l'extension recherche le contenu et l'ajoute s'il n'est pas déjà enregistré. Le panneau affiche un état de chargement, une confirmation et un lien vers Brief4you.

**Acceptation :** l'utilisateur reçoit un retour visible pendant puis après la sauvegarde ; une erreur reste visible. Une nouvelle analyse peut entraîner un coût.

**FR-20 — Actions et contenu.** Le panneau propose les projets, l'ajout à la liste de podcast et la création de podcast. Il affiche les sections de l'analyse et, pour YouTube, des chapitres repliables permettant de contrôler la vidéo.

**FR-21 — Autres entrées.** L'extension propose un bouton sous le lecteur YouTube, une action de menu contextuel pour les liens et un sélecteur de PDF local. Les trois derniers contenus et leur état sont affichés lorsqu'ils sont disponibles.

**Acceptation :** l'ajout depuis le menu contextuel produit une notification ou un retour d'état adapté ; la navigation YouTube entre vidéos ne doit pas créer plusieurs boutons identiques.

**FR-22 — Texte configurable.** L'administrateur peut modifier le message affiché après le lancement d'un podcast et le libellé du lien vers Brief4you, en français et en anglais.

### Versions

**FR-23 — Visibilité des versions.** Les interfaces doivent permettre de connaître leur version et celle du serveur ; la version réellement déployée doit pouvoir être comparée au code.

**Acceptation :** les informations de version côté client et serveur sont accessibles sans supposer que les deux correspondent.

## 6. Exigences non fonctionnelles

- **Confidentialité :** séparer les bibliothèques et documents privés par utilisateur. Les PDF et données transmis aux fournisseurs doivent être traités conformément aux autorisations applicables.
- **Sécurité :** protéger les accès, limiter les privilèges et ne jamais inclure de secrets dans les documents. L'authentification repose exclusivement sur Google / Neon Auth + jeton d'application Bearer (l'ancien mécanisme `X-API-Key` est désactivé côté serveur) ; les utilisateurs peuvent supprimer définitivement leur compte et leurs données privées via `DELETE /api/me` dans l'application.
- **Fiabilité :** conserver les contenus enregistrés lorsqu'une analyse échoue ; afficher les erreurs et permettre une nouvelle tentative lorsque approprié. Un redémarrage du service peut interrompre un podcast en cours.
- **Transparence :** signaler les analyses automatiques, leurs limites et les coûts possibles ; ne pas présenter du contenu inventé ou non traité comme une analyse fiable.
- **Localisation :** prendre en charge le français et l'anglais pour les principales interfaces et la langue des nouvelles analyses.
- **Compatibilité :** préserver les contrats communs entre le web, iOS et Chrome lors des évolutions de l'API.
- **Temps d'attente :** présenter un état de chargement clair, notamment après la mise en veille éventuelle du service Render. Aucun objectif de latence garanti n'est défini.
- **Tests et coûts :** privilégier les tests ciblés avec fournisseurs simulés ; demander une autorisation avant les appels réels payants et les changements de production.

## 7. Dépendances et contraintes

| Dépendance | Rôle / conséquence |
|---|---|
| YouTube | Source vidéo, lecteur officiel et métadonnées ; certaines vidéos ne permettent pas l'intégration. |
| TranscriptAPI | Fourniture de transcription et, selon disponibilité, d'horodatages et de métadonnées. |
| Google Gemini | Analyses, certains chapitres et scripts de podcast ; peut aussi fournir la synthèse vocale. |
| Fish Audio | Fournisseur vocal alternatif pour les podcasts. |
| Neon | Authentification et base de données. |
| Render | Hébergement de l'API et de l'application web ; une mise en veille peut rallonger le premier accès. |
| Stockage objet privé compatible S3 | Conservation des PDF et fichiers audio de podcast ; sa configuration réelle doit être vérifiée. |
| Chrome / iOS | Permissions et comportements de plateforme ; le chargement de l'extension dans Chrome réel reste à vérifier. |

## 8. Points ouverts et risques

1. **Indicateurs de succès :** quels usages, taux de réussite, délais et coûts faut-il mesurer ? Aucune cible n'est encore validée.
2. **Distribution :** calendrier, public cible et exigences de publication App Store / Chrome Web Store à décider.
3. **Validation réelle :** connexion Chrome, menu contextuel, bouton YouTube, recherche de chapitre et import de PDF protégé restent à essayer dans Chrome. Les appels réels aux fournisseurs et le stockage R2 pour les PDF restent à vérifier.
4. **Données sensibles :** préciser les types de documents autorisés, la politique de conservation/suppression et les obligations de confidentialité avant une utilisation élargie.
5. **Coûts :** l'analyse automatique à la capture (extension Chrome et partage iOS) est configurable par offre (`free` / `admin` / `owner`) dans **Admin → RSS & plans** (`auto_analyze_capture_plans`).
6. **App Store :** `DELETE /api/me` (suppression de compte intégrée) et la désactivation du repli `X-API-Key` sont en place ; il reste à activer **Sign in with Apple** (Apple Developer Portal, Xcode, Neon Auth) et à supprimer `API_KEY` des variables d'environnement Render avant soumission.
7. **Versions :** consulter `GET /api/version` et le pied de page / `Profil` pour comparer les versions client et serveur déployées.
8. **Design & Logo :** le logo actif est **Logo B** et les jetons/règles UI vivent dans `docs/DESIGN.md`, `docs/design-tokens.json` et `docs/COMPONENT_CATALOGUE.md`.

## 9. Références pour la poursuite du développement

- Description technique et diagrammes : `brief4you-architecture-handoff.md`, dans le même dossier que ce PRD.
- Dépôt web, API et extension : `Jackkk/links-app`.
- Dépôt iPhone et extension de partage : `Jackkk/MyTestApp`.
- Version du code examinée pour l'architecture : API/web 1.1.0, commit `0100482db7bc27c4da4690e8481d9a955bbe43fe` ; iOS 1.2 build 5, commit `9309bef967597d9b22b0e1350b26f4fc57e0e4c1`.

**Instruction de reprise suggérée :** « Utilise ce PRD pour comprendre les besoins produit et le document d'architecture pour les détails techniques. Vérifie le code et les versions actuelles avant d'agir. Distingue les exigences validées des propositions. Ne lance pas d'appels payants, de déploiement ou de modification de production sans mon accord. »
