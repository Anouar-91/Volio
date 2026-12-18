# Volio pour macOS

Règle le volume de chaque application depuis la barre des menus. Baisse le son de ton navigateur, garde ta musique au même niveau et coupe une autre app en un clic.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/volio-dark.png">
  <img src="Docs/volio-light.png" alt="Volio avec trois apps, un volume par app et Discord en sourdine" width="358">
</picture>

## Installer la bêta

Volio fonctionne sur les Mac Intel et Apple Silicon à partir de macOS 14.4.

1. Télécharge l’archive de l’application depuis les [versions de Volio](https://github.com/Anouar-91/Volio/releases).
2. Décompresse l’archive, glisse Volio dans Applications puis ouvre-le.
3. Lance une lecture et clique sur les trois curseurs dans la barre des menus. Au premier réglage, autorise l’accès à l’audio du système.

La bêta est signée localement et n’a pas été notariée par Apple. Consulte la [notice](LISEZ-MOI.txt) si macOS bloque l’ouverture ou si tu n’entends plus une app.

## Utilisation

- Déplace le curseur pour doser le volume d’une app entre 0 et 100 %. Les onglets d’un même navigateur partagent un réglage.
- Clique sur le haut-parleur pour couper ou réactiver le son. Clique sur le pourcentage pour revenir à 100 %.
- Les réglages sont mémorisés sur le Mac. Quitter Volio rétablit la lecture d’origine.
- L’ouverture à la connexion est facultative. Le traitement est local et aucun son n’est enregistré.

## Compiler

Ouvre le dossier du projet dans le Terminal d’un Mac avec Xcode, le SDK macOS et Swift. La version utilisée pour cette distribution est Swift 6.2.1 en mode Swift 5, avec le SDK macOS 26.1. La cible de déploiement est macOS 14.4.

```sh
./Test.command
./Build.command
```

Le produit universel est dans `.build/Volio.app`. La signature est ad hoc. Les scripts ne téléchargent rien et n’installent aucun pilote. Un changement de binaire peut demander une nouvelle autorisation audio. Préfère un seul exemplaire de l’app en fonctionnement.

## Principes

- `Applications.swift` regroupe les processus par app. Les niveaux sont mémorisés avec l’identifiant du bundle. Les processus d’un navigateur peuvent se partager un curseur. Les services WebKit non attribuables sont regroupés.
- `Mixer.swift` suit les changements de sortie, les processus qui démarrent et les reprises de lecture. Le travail de contrôle des périphériques se fait sur une file série. Une app à son niveau d’origine n’a pas de circuit de traitement.
- `Hardware.swift` crée un tap privé stéréo pour les processus de chaque app atténuée et un périphérique agrégé privé. Le tap ne coupe le flux d’origine que pendant sa lecture. Le périphérique principal reste la sortie par défaut. Le mélangeur ne change pas la sortie système.
- `AudioIO.c` lit uniquement les buffers audio du tap et transmet le signal au périphérique. Les éventuelles entrées matérielles sont désactivées pour le callback. La variation de gain est lissée sur huit millisecondes. Aucun fichier audio n’est créé.
- `Controls.swift`, `Panel.swift` et `Main.swift` gèrent l’interface et les préférences locales. Le lancement à la connexion reste facultatif.

## Tests

`./Test.command` utilise des buffers synthétiques et des périphériques simulés. Il vérifie les gains, les transitions, la sourdine, les formats de buffers, la persistance, le changement de périphérique et le nettoyage des circuits. Il ne demande aucun accès au son. L’option `--preview` produit en plus des vues SwiftUI de démonstration et une icône dans `.build`. Les icônes de tiers ne sont pas incluses. Elles sont chargées depuis les applications présentes sur le Mac.

## Contrôle en conditions réelles

1. Commence à faible volume avec deux apps sur la sortie par défaut. Baisse l’une à 25 % et garde l’autre à 100 %.
2. Accepte l’accès audio à l’invite de macOS si tu souhaites utiliser la fonction. Vérifie l’absence d’écho et la stabilité de la deuxième source.
3. Active puis désactive la sourdine. Ferme et rouvre la première app. Relance la lecture et vérifie le retour à 25 %.
4. Teste le branchement ou le retrait d’un casque, puis le retour à 100 %. Vérifie le rétablissement du son direct une fois Volio quitté.

Les tests automatisés ne permettent pas de conclure sur le son audible, les flux protégés ou la latence de chaque périphérique.

## Documentation Apple

- [Core Audio et taps par processus](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)
- [Comportement de la sourdine](https://developer.apple.com/documentation/coreaudio/catapmutebehavior)
- [Autorisations audio sous macOS](https://support.apple.com/fr-fr/guide/mac-help/mchld6aa7d23/mac)
