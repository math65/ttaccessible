# TTAccessible et TeamTalk 5

Fonctions manquantes ou incomplètes sur macOS · 18 décembre 2026

[Télécharger le document Word](TTAccessible-TeamTalk5.docx?raw=true) · [Télécharger la version HTML avec sommaire](TTAccessible-TeamTalk5.html?raw=true)

## Bilan

**65 écarts fonctionnels** ressortent de la comparaison. Pour 15 d’entre eux, aucune fonction correspondante n’a été repérée dans TTAccessible. Pour les 50 autres, une fonction proche existe déjà, avec des possibilités différentes ou plus limitées. Chaque fiche regroupe les réglages qui répondent au même besoin.

**Pour participer à une conversation**, les principaux manques sont l’ouverture du micro à la voix, le relais d’une personne, la webcam et le partage de fenêtre. La vidéo d’un fichier fonctionne déjà. Un abonnement au bureau ne suffit pas à en afficher l’image.

**Pour administrer un serveur**, les écarts concernent en particulier le bannissement limité à un canal, les opérateurs automatiques, les codecs et la sélection des événements enregistrés par le serveur.

**Pour utiliser VoiceOver**, trois commandes Qt méritent une attention particulière. Elles permettent de savoir immédiatement qui parle ou diffuse, d’écouter les informations de la sélection et de connaître la latence sans changer de fenêtre.

### Versions et portée

- [TTAccessible 1.13.0-beta.7, build 63](https://github.com/math65/ttaccessible/commit/16a3c36ac4544bce06df24184a5a4ee8ef7887cc) · branche main · 16a3c36ac454 · 14 décembre 2026.
- [TeamTalk 5.24.0 en développement](https://github.com/BearWare/TeamTalk5/commit/c14309c27778666d97c4dcbe9b7e49749bcefaa5) · branche master · c14309c27778 · 17 décembre 2026.

La référence est le client de bureau Qt officiel sur Mac. Les versions publiées peuvent différer de ces branches. Le serveur autonome, les exemples de programmation, les clients mobiles, Classic Windows et les autres plateformes ne font pas partie du décompte.

### Comment lire les fiches

**Absente** signifie qu’aucune commande ni mise en œuvre équivalente n’a été trouvée dans le code examiné. **Partielle** indique ce qui reste à faire et ce qui est déjà possible. Les liens renvoient à la version étudiée, côté Qt puis côté TTAccessible. Le second lien situe la fonction la plus proche ou le réglage examiné.

L’analyse croise les menus, les boîtes de dialogue, les préférences, les appels au SDK TeamTalk, les contrôleurs Swift et l’aide française. Elle a été réalisée sous Linux sans exécution des deux applications sur macOS. Les différences de raccourcis et les comportements liés aux droits, au serveur ou à VoiceOver restent à valider en session.

## Parole, écoute et relais

### 01 · Activation vocale

**Absente.** Transmettre dès que le micro dépasse un seuil réglable, suivre le niveau sur un indicateur et suspendre cette détection pendant une absence. Les modes micro ouvert, appui pour parler et mixte ne détectent pas la parole.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · 90-preferences.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/90-preferences.md)

### 02 · Verrouillage de la touche de parole

**Partielle.** Qt transforme la touche de parole en interrupteur avec un appui pour ouvrir et un autre pour fermer. Le mode mixte de TTAccessible offre une autre façon de laisser le micro ouvert. La même option de verrouillage reste à vérifier au clavier.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · 50-talking.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/50-talking.md)

### 03 · Gain automatique du micro

**Partielle.** Activer et désactiver la correction automatique du niveau indépendamment de la réduction du bruit et de l’annulation d’écho. Le gain manuel et ces deux traitements existent déjà.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · 65-audio-setup.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/65-audio-setup.md)

### 04 · Relais de la voix

**Absente.** Choisir une personne et réémettre directement sa voix vers son propre canal, sous réserve des droits et des conditions de transmission. Capturer le son global d’une application ne permet pas la même sélection.

[Qt · mainwindow.cpp L5324](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L5324) · [TTAccessible · 75-streaming.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/75-streaming.md)

### 05 · Relais du média d’une personne

**Absente.** Retransmettre uniquement le flux média reçu de cet utilisateur. Le mixeur permet de régler ce qu’on entend localement.

[Qt · mainwindow.cpp L6581](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L6581) · [TTAccessible · 60-mixer.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/60-mixer.md)

## Caméra, vidéo et partage d’écran

### 06 · Émission par webcam

**Absente.** Choisir et tester une caméra, définir la résolution, la cadence, le format d’image et le débit, puis démarrer ou arrêter la vidéo en direct. La vidéo de fichier suit un autre circuit.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · Video.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Video.swift)

### 07 · Réception des webcams

**Absente.** Afficher l’image en direct des participants. Le panneau vidéo actuel traite les images des médias diffusés.

[Qt · uservideowidget.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/uservideowidget.cpp) · [TTAccessible · Video.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Video.swift)

### 08 · Abonnements vidéo

**Absente.** Recevoir ou couper la caméra d’une personne, définir le choix initial et intercepter la vidéo avec les droits requis. Les autorisations de transmettre ne règlent pas la réception.

[Qt · mainwindow.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.ui) · [TTAccessible · UserSubscriptionOption.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Models/UserSubscriptionOption.swift)

### 09 · Vues vidéo multiples

**Partielle.** Afficher plusieurs sources simultanées en mosaïque, les détacher et personnaliser le libellé incrusté. Le contrôleur Swift suit une source active à la fois.

[Qt · videogridwidget.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/videogridwidget.cpp) · [TTAccessible · Video.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Video.swift)

### 10 · Capture d’image

**Partielle.** Enregistrer une image vidéo en PNG depuis le menu de la vue. Aucune commande équivalente repérée dans le panneau média.

[Qt · userimagewidget.cpp L194](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/userimagewidget.cpp#L194) · [TTAccessible · 30-main-window.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/30-main-window.md)

### 11 · Partage d’une fenêtre macOS

**Absente.** Choisir une fenêtre à diffuser, régler la qualité des couleurs, les mises à jour et le partage du curseur. L’audio d’une application peut déjà être diffusé seul. Qt masque sur Mac les choix bureau entier et fenêtre active.

[Qt · desktopsharedlg.cpp L119](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/desktopsharedlg.cpp#L119) · [TTAccessible · 75-streaming.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/75-streaming.md)

### 12 · Affichage du bureau reçu

**Partielle.** Ouvrir les partages reçus en grille ou en fenêtre, suivre le pointeur et sauvegarder une capture PNG. Les abonnements et interceptions de bureau figurent déjà dans TTAccessible.

[Qt · userdesktopwidget.cpp L245](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/userdesktopwidget.cpp#L245) · [TTAccessible · UserSubscriptionOption.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Models/UserSubscriptionOption.swift)

### 13 · Contrôle à distance

**Absente.** Demander ou retirer l’accès, autoriser les entrées d’un participant, transmettre et traiter les actions du clavier et de la souris. L’efficacité dépend des autorisations système.

[Qt · mainwindow.cpp L3894](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L3894) · [TTAccessible · UserSubscriptionOption.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Models/UserSubscriptionOption.swift)

### 14 · Autorisations automatiques de contrôle

**Absente.** Mémoriser les accès au bureau par serveur, canal ou utilisateur. Le droit attribué au compte sur le serveur ne remplace pas ce consentement local.

[Qt · desktopaccessdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/desktopaccessdlg.cpp) · [TTAccessible · 85-administration.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/85-administration.md)

## Connexion et partage de serveurs

### 15 · Annuaire en ligne

**Absente.** Rechercher des serveurs officiels, publics ou non officiels et consulter pays, fréquentation et message du jour avant la connexion. Le gestionnaire local accepte déjà les imports.

[Qt · serverlistdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverlistdlg.cpp) · [TTAccessible · 20-servers.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/20-servers.md)

### 16 · Publication dans l’annuaire

**Absente.** Proposer à BearWare un serveur enregistré pour publication et suivre la validation. La connexion par compte BearWare existe indépendamment.

[Qt · serverlistdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverlistdlg.cpp) · [TTAccessible · 20-servers.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/20-servers.md)

### 17 · Codes de connexion

**Absente.** Générer un code de partage et saisir un code reçu pour retrouver un serveur. Qt avertit que la génération publie des informations de connexion. Les liens tt:// et fichiers .tt sont déjà utilisables.

[Qt · serverlistdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverlistdlg.cpp) · [TTAccessible · 20-servers.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/20-servers.md)

### 18 · Gestion des connexions récentes

**Partielle.** Disposer d’une liste distincte des derniers hôtes, en retirer un, vider la liste ou convertir une entrée en favori. La reconnexion au dernier serveur existe.

[Qt · serverlistdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverlistdlg.cpp) · [TTAccessible · 20-servers.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/20-servers.md)

### 19 · Copie d’une fiche serveur

**Partielle.** Dupliquer directement une entrée sous un autre nom pour changer de compte ou de canal. La duplication d’un profil porte sur un ensemble plus large.

[Qt · serverlistdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverlistdlg.cpp) · [TTAccessible · 20-servers.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/20-servers.md)

### 20 · Canal initial à créer

**Partielle.** Définir sur la fiche du serveur les attributs à utiliser si le canal demandé doit être créé, par exemple classe ou canal masqué. Le chemin et le mot de passe sont déjà pris en charge.

[Qt · channeltypedlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/channeltypedlg.cpp) · [TTAccessible · SavedServerRecord.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Models/SavedServerRecord.swift)

### 21 · Préréglages intégrés aux fichiers .tt

**Partielle.** Créer un fichier qui propose aussi des réglages du client destinataire, notamment la touche de parole, l’activation vocale et la caméra. Le pseudo et le genre sont déjà exportés et reconnus à l’import, l’activation vocale est détectée puis ignorée. Les identifiants de connexion sont des champs distincts.

[Qt · generatettfile.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/generatettfile.ui) · [TTAccessible · TTFileService.swift L328](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TTFileService.swift#L328)

### 22 · Ports de départ locaux

**Partielle.** Imposer les ports TCP et UDP utilisés sur le Mac. Les ports de destination sont configurables, les deux ports locaux sont passés à zéro pour une attribution automatique.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · Connection.swift L687](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Connection.swift#L687)

### 23 · Taille maximale des paquets

**Absente.** Demander à la connexion la taille maximale de charge utile acceptée sur le trajet réseau. Aucun appel à TT_QueryMaxPayload repéré dans le client Swift.

[Qt · mainwindow.cpp L2366](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L2366) · [TTAccessible · Connection.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Connection.swift)

## Canaux, comptes et modération

### 24 · Bannissement limité au canal

**Partielle.** Expulser et bannir du seul canal, consulter sa liste de bannis et lever les exclusions dans ce périmètre. TTAccessible permet l’expulsion du canal et le bannissement serveur. Sa requête de liste passe l’identifiant de canal zéro.

[Qt · onlineusersdlg.cpp L170](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/onlineusersdlg.cpp#L170) · [TTAccessible · Administration.swift L412](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Administration.swift#L412)

### 25 · Opérateur automatique

**Partielle.** Définir sur le compte les canaux où la personne sera automatiquement opératrice. La promotion manuelle et les droits généraux sont disponibles.

[Qt · useraccountdlg.cpp L183](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/useraccountdlg.cpp#L183) · [TTAccessible · Administration.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Administration.swift)

### 26 · Journalisation du serveur

**Partielle.** Sélectionner, avec le protocole 5.10 ou supérieur, dans les propriétés les événements consignés par le serveur. Le journal de diagnostic local et les annonces VoiceOver ont d’autres usages.

[Qt · serverpropertiesdlg.cpp L191](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverpropertiesdlg.cpp#L191) · [TTAccessible · Administration.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Administration.swift)

### 27 · Choix du codec du canal

**Partielle.** Créer ou configurer un canal sans audio, en Speex ou en Speex à débit variable, avec qualité et paramètres correspondants. L’éditeur Swift expose Opus. Il préserve le codec différent d’un canal existant lors d’une modification.

[Qt · channeldlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/channeldlg.cpp) · [TTAccessible · ChannelManagement.swift L312](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+ChannelManagement.swift#L312)

### 28 · Réglages fins d’Opus

**Partielle.** Choisir le débit variable, la suppression des silences, l’intervalle d’envoi et la durée de trame. À la création, TTAccessible fixe le débit variable sur actif, la suppression des silences sur inactive et les deux durées à 40 ms.

[Qt · channel.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/channel.ui) · [TTAccessible · ChannelManagement.swift L214](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+ChannelManagement.swift#L214)

### 29 · Volume vocal imposé au canal

**Partielle.** Fixer un niveau commun pour tous les intervenants dans les propriétés du canal. Le réglage individuel du mixeur agit à l’écoute.

[Qt · channeldlg.cpp L380](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/channeldlg.cpp#L380) · [TTAccessible · ChannelManagement.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+ChannelManagement.swift)

### 30 · Consultation sans modification

**Partielle.** Ouvrir une fiche complète de canal en lecture seule, y compris sans droit de modification. L’arbre donne des informations et un formulaire d’édition existe. Vérifier avec un compte ordinaire.

[Qt · mainwindow.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.ui) · [TTAccessible · ConnectedServerViewController+ChannelActions.swift L91](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/ConnectedServerViewController+ChannelActions.swift#L91)

### 31 · Déplacement en deux temps

**Partielle.** Mettre des utilisateurs de côté puis sélectionner le canal de destination dans l’arbre. Les déplacements individuels et la sélection de plusieurs personnes d’un canal sont déjà possibles dans une boîte de dialogue.

[Qt · mainwindow.cpp L5218](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L5218) · [TTAccessible · 85-administration.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/85-administration.md)

### 32 · Tri des utilisateurs connectés

**Partielle.** Basculer entre identifiant et pseudo en ordre croissant ou décroissant dans la liste globale. La fenêtre Swift trie elle-même les lignes.

[Qt · onlineusersdlg.cpp L173](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/onlineusersdlg.cpp#L173) · [TTAccessible · ConnectedUsersViewController.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/ConnectedUsersViewController.swift)

## Diffusion de médias et enregistrement

### 33 · Écoute avant diffusion

**Absente.** Tester localement un fichier, mettre en pause et arrêter sans envoyer de son au canal. Le retour audio des sources en direct est une autre commande.

[Qt · streammediafiledlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/streammediafiledlg.cpp) · [TTAccessible · 75-streaming.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/75-streaming.md)

### 34 · Point de départ et répétition

**Partielle.** Définir la position avant l’envoi et répéter le fichier en boucle. Le démarrage Swift part de zéro. Pause, reprise et déplacement pendant la lecture existent.

[Qt · streammediafile.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/streammediafile.ui) · [TTAccessible · MediaStreaming.swift L97](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+MediaStreaming.swift#L97)

### 35 · Vidéo d’un fichier

**Partielle.** Décider d’envoyer uniquement le son ou régler le débit VP8. Le code choisit la vidéo selon le contenu détecté avec une valeur par défaut de 512 kbit/s.

[Qt · streammediafiledlg.cpp L83](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/streammediafiledlg.cpp#L83) · [TTAccessible · Video.swift L38](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Video.swift#L38)

### 36 · Traitement du son diffusé

**Partielle.** Choisir aucun traitement, TeamTalk ou Speex DSP, régler le gain automatique et le bruit, ou couper un côté. TTAccessible règle le gain de diffusion et conserve les deux côtés actifs.

[Qt · streammediafiledlg.cpp L63](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/streammediafiledlg.cpp#L63) · [TTAccessible · MediaStreaming.swift L588](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+MediaStreaming.swift#L588)

### 37 · Historique de diffusion

**Partielle.** Réutiliser ou supprimer des entrées de l’historique des fichiers et vider la liste. TTAccessible mémorise déjà les URL et les sources audio récentes.

[Qt · streammediafiledlg.cpp L177](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/streammediafiledlg.cpp#L177) · [TTAccessible · 75-streaming.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/75-streaming.md)

### 38 · Sources de l’enregistrement mixé

**Partielle.** N’enregistrer que les voix ou que les médias. Le fichier mixé demande les deux flux ensemble. Les modes mixé, séparé et simultané sont disponibles.

[Qt · mediastorage.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mediastorage.ui) · [TTAccessible · Audio.swift L1914](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Audio.swift#L1914)

### 39 · Journaux texte automatiques

**Partielle.** Choisir des dossiers séparés pour écrire au fil de l’eau les messages de canal et les conversations privées. L’historique interne et l’export manuel restent utilisables.

[Qt · mediastoragedlg.cpp L87](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mediastoragedlg.cpp#L87) · [TTAccessible · 55-messages.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/55-messages.md)

## Administration et diagnostics complémentaires

### 40 · Conserver les personnes déconnectées

**Partielle.** Garder leur fiche dans la liste des utilisateurs après leur départ. L’historique de session signale déjà les départs.

[Qt · onlineusers.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/onlineusers.ui) · [TTAccessible · ConnectedUsersViewController.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/ConnectedUsersViewController.swift)

### 41 · Colonnes des comptes

**Partielle.** Voir et trier le canal initial et la date de modification depuis la liste. TTAccessible indique déjà la dernière connexion et permet de modifier le canal dans la fiche.

[Qt · useraccountsdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/useraccountsdlg.cpp) · [TTAccessible · UserAccountsViewController.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/UserAccountsViewController.swift)

### 42 · Variables du message du jour

**Partielle.** Insérer depuis un menu le nombre de connexions, la durée de fonctionnement ou le dernier utilisateur. L’édition du texte existe. La substitution de variables tapées manuellement dépend du serveur.

[Qt · serverpropertiesdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverpropertiesdlg.cpp) · [TTAccessible · 85-administration.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/85-administration.md)

### 43 · Trafic détaillé du serveur

**Partielle.** Ventiler les octets reçus et émis entre vidéo, médias, bureau et transferts de fichiers, afficher les débits et choisir l’intervalle de mise à jour. La vue Swift affiche les totaux, la voix et les pings avec actualisation toutes les cinq secondes.

[Qt · serverstatsdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/serverstatsdlg.cpp) · [TTAccessible · StatsViewController.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/StatsViewController.swift)

### 44 · Pertes par utilisateur

**Partielle.** En plus des pertes vocales, distinguer les images de caméra perdues, les paquets audio média et les images vidéo média perdues.

[Qt · userinfodlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/userinfodlg.cpp) · [TTAccessible · 80-users.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/80-users.md)

### 45 · Abonnements des comptes web

**Partielle.** Restaurer les abonnements propres à chaque utilisateur BearWare lors de son retour. TTAccessible propose la mémoire des volumes et des abonnements par défaut communs.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · AppPreferences.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Models/AppPreferences.swift)

## Messages et transferts

### 46 · Indicateur de saisie privée

**Absente.** Signaler que l’on écrit et annoncer que le correspondant est en train de rédiger un message, avant l’envoi.

[Qt · textmessagedlg.cpp L235](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/textmessagedlg.cpp#L235) · [TTAccessible · PrivateMessagesViewController.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/PrivateMessagesViewController.swift)

### 47 · Répondre à un message sélectionné

**Partielle.** Reprendre l’expéditeur et le contenu du message depuis la commande Répondre. Dans TTAccessible on peut déjà copier le message puis rédiger sa réponse.

[Qt · chattextlist.cpp L423](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/chattextlist.cpp#L423) · [TTAccessible · ChatTableView.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/ChatTableView.swift)

### 48 · Actions sur l’historique

**Partielle.** Ouvrir les détails avec date, auteur et texte, choisir entre copie complète et contenu seul, tout copier ou effacer la vue. La copie d’un message et l’export sont disponibles.

[Qt · chattextlist.cpp L403](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/chattextlist.cpp#L403) · [TTAccessible · 55-messages.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/55-messages.md)

### 49 · Rappel des messages envoyés

**Partielle.** Retrouver dans le champ de saisie les derniers textes avec les flèches haut et bas, jusqu’à 50 entrées dans Qt. À vérifier sur Mac avec et sans VoiceOver.

[Qt · chatlineedit.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/chatlineedit.cpp) · [TTAccessible · 55-messages.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/55-messages.md)

### 50 · Présentation des discussions

**Partielle.** Basculer entre texte continu et liste, éditer les modèles d’affichage par type de message et composer le format de date. TTAccessible fournit des listes et un choix d’horodatage relatif.

[Qt · chattemplatesdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/chattemplatesdlg.cpp) · [TTAccessible · 90-preferences.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/90-preferences.md)

### 51 · Glisser-déposer

**Partielle.** Déposer des fichiers pour les envoyer, déposer un .tt sur l’arbre ou déplacer une sélection de personnes vers un canal à la souris. Les actions correspondantes sont proposées au clavier.

[Qt · channelstree.cpp L505](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/channelstree.cpp#L505) · [TTAccessible · ChannelFilesViewController.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/ChannelFilesViewController.swift)

### 52 · Fin du téléchargement

**Partielle.** Ouvrir directement le fichier depuis le dialogue de transfert et choisir la fermeture automatique à la fin. TTAccessible affiche la progression et permet l’annulation.

[Qt · filetransfer.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/filetransfer.ui) · [TTAccessible · ChannelFilesViewController.swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/ChannelFilesViewController.swift)

## Annonces, clavier et interface

### 53 · Qui parle ou diffuse en ce moment

**Partielle.** Lire en une commande les noms regroupés par voix, média, webcam et bureau. F9 annonce l’état audio local et l’arbre indique les personnes qui parlent.

[Qt · mainwindow.cpp L5502](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L5502) · [TTAccessible · 96-shortcuts.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/96-shortcuts.md)

### 54 · Lecture immédiate des fiches

**Partielle.** Faire annoncer directement les informations de la sélection ou du canal courant. TTAccessible permet de parcourir l’arbre et de lire la fiche utilisateur avec VoiceOver.

[Qt · mainwindow.cpp L6206](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L6206) · [TTAccessible · 96-shortcuts.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/96-shortcuts.md)

### 55 · Annonce des statistiques du client

**Partielle.** Déclencher un ping et lire le trafic reçu et envoyé ainsi que la latence sans ouvrir la fenêtre des statistiques du serveur.

[Qt · mainwindow.cpp L8140](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L8140) · [TTAccessible · 96-shortcuts.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/96-shortcuts.md)

### 56 · Texte des annonces

**Partielle.** Modifier la formulation des événements avec des variables, restaurer les formulations et suspendre globalement la synthèse depuis le menu. Le choix des événements et du mode en arrière-plan existe.

[Qt · preferencesdlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferencesdlg.cpp) · [TTAccessible · 92-sounds-announcements.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/92-sounds-announcements.md)

### 57 · Voix de synthèse intégrée

**Partielle.** Pour les moteurs Qt disponibles, choisir voix, langue, débit et volume dans le client. Les réglages système de VoiceOver et les modes de notification de TTAccessible restent disponibles.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · 92-sounds-announcements.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/92-sounds-announcements.md)

### 58 · Messages d’état

**Partielle.** Configurer les textes et événements de la barre d’état indépendamment de la synthèse, et les afficher dans le chat. TTAccessible sépare l’historique système de la conversation.

[Qt · statusbardlg.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/statusbardlg.cpp) · [TTAccessible · 30-main-window.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/30-main-window.md)

### 59 · Lecture des sons concurrents

**Partielle.** Choisir entre lecture successive, superposition et mode par défaut, et sélectionner l’utilisation du périphérique de sortie TeamTalk. Les packs personnalisés et le niveau sonore existent.

[Qt · preferencesdlg.cpp L620](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferencesdlg.cpp#L620) · [TTAccessible · 92-sounds-announcements.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/92-sounds-announcements.md)

### 60 · Raccourcis globaux supplémentaires

**Partielle.** Attribuer des touches au gain micro, au volume général, à la coupure de la sortie, à la réinitialisation audio et à l’affichage de la fenêtre. La personnalisation globale Swift vise surtout le micro et le push-to-talk.

[Qt · shortcutsmodel.cpp](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/shortcutsmodel.cpp) · [TTAccessible · 90-preferences.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/90-preferences.md)

### 61 · Arbre des canaux

**Partielle.** Choisir les icônes, la coloration du dernier intervenant, la longueur maximale des libellés, le développement automatique et l’action du double-clic. Le tri, la recherche et le choix du nom affiché existent.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · 90-preferences.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/90-preferences.md)

### 62 · Fenêtre et démarrage

**Partielle.** Choisir le démarrage réduit, la réduction dans la zone de notification, le maintien au premier plan, la confirmation de sortie et le contenu du titre. Le comportement exact de la zone de notification dépend de macOS.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · 90-preferences.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/90-preferences.md)

### 63 · Dialogues automatiques

**Partielle.** Choisir les fenêtres à ouvrir pour le message du jour, une exclusion, un message privé ou la liste des serveurs au démarrage. Les annonces et notifications couvrent déjà une partie du besoin.

[Qt · preferences.ui](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/preferences.ui) · [TTAccessible · 90-preferences.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/90-preferences.md)

### 64 · Réinitialisation générale

**Partielle.** Rétablir les préférences par une commande dédiée. Créer un profil neuf reste possible sans remplacer les réglages du profil en cours.

[Qt · mainwindow.cpp L6129](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mainwindow.cpp#L6129) · [TTAccessible · 94-profiles.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/94-profiles.md)

### 65 · Langues d’interface

**Partielle.** Le dépôt Qt contient aussi des traductions allemande, espagnole, italienne, portugaise, ukrainienne et d’autres langues. TTAccessible propose anglais, français, russe et turc. La présence d’un catalogue ne garantit pas sa traduction complète.

[Qt · languages](https://github.com/BearWare/TeamTalk5/tree/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/languages) · [TTAccessible · 90-preferences.md](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/Help/Source/fr/90-preferences.md)

## Ce qui est déjà couvert

- **Communication.** Messages privés, canal et serveur, statut Question, absence automatique, liens cliquables et export de conversations.
- **Audio.** Retour de sa propre voix, test micro, mixeur individuel, réglage séparé voix et médias, balance, sourdine, solo, réduction de bruit et annulation d’écho.
- **Diffusion.** Fichiers audio et vidéo, URL, applications, VoiceOver et périphériques. Enregistrement WAV ou OGG, mixé ou par personne.
- **Serveurs.** Profils distincts, connexion BearWare, certificats, liens tt://, import et export .tt, reconnexion et retour au canal précédent.
- **Administration.** Comptes, droits, salle de classe, canaux masqués, restrictions de transmission, durée maximale des flux, déplacement groupé et sauvegarde de la configuration.

### Cas écartés après vérification

- **Ports du serveur.** L’aide les décrit comme informatifs. Le [formulaire Swift](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/AppKit/ServerPropertiesViewController.swift#L230) lit bien les deux champs et le [contrôleur](https://github.com/math65/ttaccessible/blob/16a3c36ac4544bce06df24184a5a4ee8ef7887cc/App/ttaccessible/Services/TeamTalkConnectionController+Administration.swift#L897) transmet leurs valeurs. Leur modification effective dépend du serveur.
- **MP3 et pare-feu Windows.** Le [sélecteur de format Qt](https://github.com/BearWare/TeamTalk5/blob/c14309c27778666d97c4dcbe9b7e49749bcefaa5/Client/qtTeamTalk/mediastoragedlg.cpp#L59) réserve le MP3 à Windows. Les exceptions au pare-feu Windows sont également hors périmètre.
- **Moteur audio.** TTAccessible emploie des composants macOS pour la capture et le mixage. L’absence d’un appel audio du SDK ne suffit donc pas à conclure qu’une fonction manque.

### Vérifications conseillées sur Mac

1. Avec deux comptes, transmettre séparément une webcam, une vidéo de fichier et une fenêtre. Contrôler ce que le destinataire peut afficher, puis ce que VoiceOver annonce.
2. Enregistrer un canal où une personne parle pendant qu’une autre diffuse un fichier. Vérifier si l’on peut isoler chaque type de flux dans le fichier mixé.
3. Sur un serveur de test, comparer les menus d’un utilisateur, d’un opérateur et d’un administrateur. Vérifier la portée du bannissement et la consultation des propriétés sans droit de modification.
4. Tester avec VoiceOver les commandes de lecture immédiate, le rappel des textes envoyés et le comportement de la touche de parole après relâchement.
