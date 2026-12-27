## v1.13.0-beta.8 (build 64) — 27/12/2026

### VoiceOver et annonces

- **Les actions du rotor s’appliquent à la ligne sous le curseur VoiceOver.** Si une autre personne était sélectionnée au clavier, vous risquiez de la mettre en sourdine ou de la déplacer par erreur. Pour ouvrir le menu de la ligne que vous parcourez, appuyez sur VO + Maj + M. Maj + F10 ouvre le menu de la sélection au clavier.
- **Vous pouvez couper les annonces de canal quand vous utilisez une autre app.** Dans Préférences > Annonces, décochez « Utiliser le même mode pour tous les types d’événements », puis choisissez « Aucune annonce » pour les messages de canal. Vous pouvez continuer à entendre vos messages privés. Vos réglages VoiceOver au premier plan restent inchangés.

### Microphone

- **Le volume d’entrée s’adapte aux canaux qui imposent un niveau.** VoiceOver annonce « Réglé par le canal » après le pourcentage. Vous retrouvez votre réglage dès que vous rejoignez un canal qui vous laisse le choix.
- **Si votre voix sature quand vous parlez fort**, cochez « Limiter les pics du micro » dans Préférences > Audio. Le limiteur est désactivé par défaut. Il s’active automatiquement dans les canaux qui imposent le volume d’entrée.
- **La voix ne se décale plus progressivement lors de la conversion du son du micro.** Si votre micro fonctionne à 44,1 kHz et votre canal à 48 kHz, vos retours sur la qualité de la voix nous seront particulièrement utiles.

### Serveurs et diffusion

- **Retrouvez vos serveurs sur une page web.** Dans le menu Serveur, choisissez Exporter la liste de serveurs, puis Page web de liens. Chaque lien s’ouvre dans un client TeamTalk et contient les mots de passe enregistrés. Les liens conservent désormais les caractères spéciaux des mots de passe et des noms de canaux.
- **Si vous n’avez pas le droit de diffuser dans un canal**, tt-Accessible vous prévient avant de rechercher le contenu de la page web.
- **Un problème qui pouvait faire planter tt-Accessible à la fermeture a été corrigé.**

Merci à Rocco Fiorentino, Johann Tan et mingviolin1997-ar pour leurs contributions.

### Téléchargement
[ttaccessible-1.13.0-beta.8-64.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.8/ttaccessible-1.13.0-beta.8-64.zip)

## v1.13.0-beta.7 (build 63) — 14/12/2026

### Diffusion et audio

- **Diffusez le son d’une vidéo YouTube à partir de son adresse.** Appuyez sur Option + Commande + U et collez le lien de la page. tt-Accessible recherche le média et le diffuse dans le canal. Cela fonctionne aussi avec d’autres sites pris en charge par yt-dlp, désormais intégré à l’application.
- **Choisissez les entrées à diffuser.** Dans la liste des sources, dépliez votre carte son avec la flèche droite, puis cochez une entrée ou une paire stéréo.
- **Choisissez où écouter TeamTalk.** Si votre carte son possède plusieurs sorties, vous pouvez par exemple réserver les sorties 3 et 4 à tt-Accessible.
- **Le mélangeur s’arrête dès que vous relâchez la flèche.** Auparavant, le volume pouvait continuer à monter ou à descendre après un appui prolongé.
- **Le volume et la position stéréo des invités sont mémorisés.** Deux invités qui utilisent le même pseudo partagent ces réglages.
- **L’annulation d’écho fonctionne à nouveau dans les canaux mono** lorsque vous écoutez sur des haut-parleurs stéréo.

### VoiceOver et langues

- **Vous pouvez relire votre message en entier avant de l’envoyer.** VoiceOver pouvait s’arrêter après quelques caractères, aussi bien dans un canal qu’en privé.
- **Lors de la première diffusion du son d’une application,** une demande d’autorisation de macOS pouvait couper le son du Mac, y compris la voix de VoiceOver. Cette bêta apporte un correctif à essayer.
- **tt-Accessible est disponible en russe** grâce à Georgy Aliabyev.

### Canaux

- **Les opérateurs peuvent donner ou retirer la parole.** Sélectionnez une personne, puis choisissez Utilisateur > Contrôle de la transmission. Vous pouvez aussi gérer ses droits pour les messages, la vidéo, le partage d’écran et la diffusion de fichiers média.
- **Vous êtes averti si vous n’avez pas le droit de parler** quand vous appuyez sur la touche de prise de parole.
- **Vous pouvez trier les canaux par ordre de création** dans Préférences > Connexion. Ce tri utilise les numéros attribués par le serveur. Lorsqu’un numéro est réutilisé après une suppression, un canal récent peut apparaître plus haut dans la liste.
- **Vous rejoignez à la connexion le canal prévu pour votre compte**, même s’il est masqué.

### Certificats TLS

- **Vous pouvez vérifier le certificat d’un serveur chiffré.** Sélectionnez le serveur, appuyez sur Commande + E, importez le certificat de l’autorité au format PEM et cochez « Vérifier le certificat du serveur ». La vérification porte sur la chaîne de certificats. Le nom du serveur n’est pas vérifié.
- **Les fichiers .tt conservent les réglages de vérification.** Si votre serveur exige un certificat client, sa clé privée est conservée dans le trousseau. À l’export, vous choisissez de l’inclure ou non. Si vous l’incluez, elle sera écrite en clair dans le fichier.

Merci à Rocco Fiorentino pour ses contributions et à Ron J. pour son signalement sur les certificats.

### Téléchargement
[ttaccessible-1.13.0-beta.7-63.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.7/ttaccessible-1.13.0-beta.7-63.zip)

## v1.13.0-beta.6 (build 62) — 18/10/2026

Une seule correction, pour les transferts de fichiers.

### Fichiers
- **L'envoi et le téléchargement de fichiers vont beaucoup plus vite.** Les transferts plafonnaient vers 500 Ko/s quelle que soit votre connexion, et plus le serveur était loin, plus ce plafond était bas. Le serveur n'y était pour rien. Sur mon serveur, un fichier de 740 Mo part maintenant à 30 Mo/s et se télécharge à 20 Mo/s. Le gain chez vous dépend de votre connexion et de celle du serveur.

### Téléchargement
[ttaccessible-1.13.0-beta.6-62.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.6/ttaccessible-1.13.0-beta.6-62.zip)

## v1.13.0-beta.5 (build 61) — 11/10/2026

Deux petites corrections, toutes deux signalées par Ron.

### Canaux
- **Les réglages du codec audio sont grisés quand quelqu'un se trouve dans le canal.** Un serveur refuse de changer le codec d'un canal tant que quelqu'un y est, vous compris, et le débit fait partie du codec. Jusqu'ici, vous ne l'appreniez qu'après avoir cliqué sur OK, par le message « Channel has active users ». Désormais, les réglages de la section Codec audio sont grisés dès l'ouverture de la fenêtre, et une ligne sous le titre en donne la raison, comme dans l'app TeamTalk officielle. Pour changer le codec, attendez que le canal soit vide.

### macOS 12 Monterey
- **« À propos de tt-Accessible » devrait maintenant apparaître en tête du menu de l'app.** C'était le dernier élément que macOS 12 oubliait encore. Je n'ai pu le vérifier que sur un macOS plus récent : si vous êtes sous Monterey, dites-moi s'il y est.

### Téléchargement
[ttaccessible-1.13.0-beta.5-61.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.5/ttaccessible-1.13.0-beta.5-61.zip)

## v1.13.0-beta.4 (build 60) — 08/10/2026

Cette bêta apporte le contrôle de la transmission : si vous gérez un canal, vous choisissez désormais qui peut y parler, y écrire ou y diffuser, comme dans l'app TeamTalk officielle.

### Choisir qui peut parler
- **Donner ou retirer la parole.** Sélectionnez une personne dans l'arbre des canaux, puis choisissez Utilisateur > Contrôle de la transmission, ou passez par son menu contextuel. Vous autorisez ou bloquez séparément les messages dans le canal, la voix, la vidéo, le partage d'écran et la diffusion de fichiers média. Une coche signifie que la personne en a le droit.
- **L'app confirme chaque changement**, par exemple « Camille peut maintenant parler » ou « Camille ne peut plus parler ».
- **Dans un canal ordinaire**, tout le monde a tous les droits tant que vous n'ôtez pas de coche. **Dans une salle de classe**, c'est l'inverse : personne ne parle tant que vous ne l'avez pas autorisé, opérateurs compris. Le sous-menu y propose aussi les cinq mêmes choix pour tout le monde d'un coup ; sélectionnez le canal lui-même pour n'afficher que ceux-là.
- Il faut être opérateur du canal, ou disposer d'un compte autorisé à modifier les canaux. Sinon, la commande reste grisée dans le menu Utilisateur et n'apparaît pas dans le menu contextuel.
- Dans la fenêtre du canal, la case « Salle de classe » vous indique désormais le Contrôle de la transmission, au lieu de vous renvoyer vers une autre app.
- La personne concernée n'est pas prévenue de ce que vous changez. L'app officielle ne la prévient pas non plus.

Merci à radio1975, qui l'avait demandé.

### Mises à jour
- **Les nouvelles versions vous sont proposées dès l'ouverture de l'app.** Jusqu'ici, la vérification attendait la fin du démarrage, puis quelques secondes de plus. Vous verrez la différence à partir de la prochaine mise à jour.

### Téléchargement
[ttaccessible-1.13.0-beta.4-60.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.4/ttaccessible-1.13.0-beta.4-60.zip)

## v1.13.0-beta.3 (build 59) — 02/10/2026

Cette bêta s'occupe des canaux où l'on parle chacun son tour, et de l'administration des serveurs. Dans ces canaux, vous ne pouviez parler qu'une fois : vous pouvez maintenant reprendre la parole à chaque tour, et l'app vous dit où vous en êtes dans la file d'attente.

### Parler chacun son tour
Sur certains serveurs, des canaux ne laissent entendre qu'une personne à la fois. Vous ouvrez votre micro, le serveur vous place dans une file d'attente et vous donne la parole quand votre tour arrive.

- **Vous pouvez parler plus d'une fois dans ces canaux.** Jusqu'ici, votre premier tour passait, puis tout ce que vous disiez ensuite se perdait, sans le moindre avertissement. C'était vrai dans tous les modes du micro, push-to-talk compris.
- **L'app vous prévient quand c'est votre tour.** Quand la parole vous revient, un son retentit et vous entendez « C'est à vous de parler ». À la fin de votre tour, un autre son, puis « Votre tour de parole est terminé ». Pendant l'attente, l'app vous donne votre place : « Vous êtes en position 3 dans la file d'attente ». L'app TeamTalk officielle joue les sons, mais ne vous dit pas votre place.
- Vous pouvez désactiver ces annonces dans Préférences > Annonces, avec « Tour de parole en file d'attente ».

### Créer et modifier un canal
- **La fenêtre du canal propose tout ce que propose l'app officielle.** En plus de ce qui existait déjà, vous pouvez désormais régler :
  - un canal « salle de classe », où seules les personnes autorisées peuvent parler ;
  - un canal où seuls les opérateurs entendent ce qui se dit ;
  - un canal masqué ;
  - un mot de passe opérateur, qui rend opérateur toute personne qui entre avec ;
  - le délai avant que la personne suivante de la file obtienne la parole ;
  - une durée maximale pour la voix et pour les médias.
- **Une chose que l'app ne sait pas encore faire** : donner ou retirer la parole dans une salle de classe. La case à cocher le précise, et vous pouvez gérer cette liste depuis un autre client.
- **Modifier un canal ne change plus son codec.** Un canal en Speex, ou sans codec du tout, passait en Opus dès que vous l'enregistriez. Changer le sujet d'un canal occupé échouait aussi, parce que le serveur refuse tout changement de codec tant qu'il y a du monde dedans.

### Administration du serveur
- **Modifier un compte n'efface plus ce que le formulaire n'affiche pas.** Enregistrer un compte effaçait ses autres réglages, dont les canaux où il devient opérateur automatiquement. Et si l'enregistrement échouait, le compte pouvait disparaître complètement, alors que l'app l'annonçait comme mis à jour.
- **Les erreurs s'affichent.** Quand le serveur refuse de créer, de modifier ou de supprimer un compte, vous savez maintenant pourquoi. « Compte mis à jour » et « Compte supprimé » ne sont plus annoncés que si l'opération a vraiment réussi.
- **Un compte qui ne s'est jamais connecté affiche « Jamais ».** Il affichait une date de 1970, que VoiceOver lisait comme une vraie date.

### Diffusion
- **Le son d'un périphérique ou d'une app que vous diffusez est encodé en meilleure qualité sur votre Mac avant de partir.** Cela ne consomme pas plus de bande passante. Merci à Rocco Fiorentino.

### À savoir
- Nous n'avons pas encore essayé un tour qui se termine pendant que vous diffusez depuis un périphérique. Si quelque chose sonne mal à ce moment-là, dites-le-nous.

### Téléchargement
[ttaccessible-1.13.0-beta.3-59.zip](https://github.com/math65/ttaccessible/releases/download/v1.13.0-beta.3/ttaccessible-1.13.0-beta.3-59.zip)
