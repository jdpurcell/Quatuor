# Quatuor

[![CI](https://github.com/gwenn-ha-dev/Quatuor/actions/workflows/ci.yml/badge.svg)](https://github.com/gwenn-ha-dev/Quatuor/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/Platform-macOS%2026.4%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-orange?logo=swift)

*🇬🇧 [English](./README.md) · 🇫🇷 Français*

App macOS native de séparation de stems — isole voix, batterie, basse et autres instruments de n'importe quel morceau, par apprentissage profond, entièrement sur le GPU Apple Silicon. Quatre stems : un quatuor.

![Quatuor après la séparation d'un morceau de 4:32 : quatre lignes, Voix en rose, Batterie en orange, Basse en violet et Autres en turquoise, chacune avec sa waveform, un curseur de volume, des boutons muet et solo et un bouton d'export MP3 ; au-dessus, la barre de lecture et « Tout exporter »](docs/img/stems.fr.png)

## Fonctionnalités

- **Glisser-déposer** n'importe quel fichier audio (MP3, WAV, FLAC, AIFF, M4A), ou le choisir avec *Parcourir…*.
- **Séparation accélérée GPU** via MLX sur Apple Silicon (Metal).
- **Stem Fission Small** sépare les quatre pistes en une seule passe.
- **Lecture multipiste synchronisée** — tous les stems au pas via `AVAudioEngine`, démarrés sur la même heure hôte.
- **Mute / solo / volume** par stem — karaoké instantané : coupe la voix et chante dessus.
- **Vue waveform** avec progression live et clic pour naviguer, **export MP3, WAV et FLAC** (un stem, tous les stems ou le mix actuel). Le format choisi est mémorisé entre les lancements.
- **Mémoire** — MLX limite son cache à 256 Mio pendant le traitement et libère le modèle et le cache après la séparation.
- Anglais et français, selon la langue du système.

| Prêt à séparer | Séparation |
|---|---|
| ![Un morceau chargé, pas encore séparé : son nom, « 4:32 · 44,1 kHz · 2 canaux », sa waveform en bleu, et les boutons Annuler et Séparer les stems](docs/img/loaded.fr.png) | ![Séparation en cours : « Séparation en cours… » au-dessus d'une barre de progression à 28 %](docs/img/separating.fr.png) |

## Installation

Télécharge **`Quatuor-<version>.dmg`** depuis la [dernière release](https://github.com/gwenn-ha-dev/Quatuor/releases/latest), ouvre-le et glisse Quatuor dans Applications. L'app est signée avec un Developer ID et notarisée par Apple : elle s'ouvre d'un double clic. Il faut un Mac Apple Silicon et macOS 26.4 ou plus récent.

La première séparation télécharge environ 887 Mo depuis Hugging Face. Quatuor conserve les poids dans son dossier Application Support pour une utilisation hors ligne et les exclut des sauvegardes.

Pour construire depuis les sources (le toolchain Metal est requis : `xcodebuild -downloadComponent MetalToolchain`) :

```sh
git clone https://github.com/gwenn-ha-dev/Quatuor.git
cd Quatuor
make package      # build/Quatuor.app
```

## Utilisation

![La fenêtre vide : une zone de dépôt en pointillés qui dit « Glisse un fichier audio ici », les formats acceptés MP3 · WAV · FLAC · AIFF · M4A et un bouton Parcourir…](docs/img/drop.fr.png)

1. Dépose un morceau sur la fenêtre. Quatuor affiche sa waveform, sa durée et sa fréquence d'échantillonnage.
2. Clique sur **Séparer les stems**. Le morceau de 4:32 de ces captures a pris environ une minute sur un M1 Pro.
3. Écoute le résultat, coupe ou isole des stems, puis choisis **MP3**, **WAV** ou **FLAC** et exporte un stem ou les quatre avec **Tout exporter**. **Exporter le mix** enregistre le morceau entier avec les volumes, sourdines et solos actuels. Le niveau est réduit uniquement pour éviter la saturation. L’export groupé applique le même gain aux quatre stems pour préserver leur équilibre. Les exports WAV et FLAC utilisent le format PCM 16 bits.

**Nouveau** ramène à la zone de dépôt ; les stems séparés sont des fichiers temporaires, supprimés quand on quitte le résultat ou l'app.

## Comment ça marche

Quatuor exécute Stem Fission Small de Meta sur le GPU avec MLX en FP16 et le réglage Medium. Chaque stem est enregistré dans un fichier WAV temporaire en virgule flottante 32 bits. Quatre instances synchronisées d’`AVAudioPlayerNode` alimentent un mélangeur suivi d’un limiteur de crête pour la lecture. L’export MP3 utilise LAME. Les exports WAV et FLAC utilisent les API audio d’Apple.

`Stem`, `StemKind` et `StemPlayer` gardent leurs noms dans tout le code : *stem* est le terme audio pour une piste séparée, et il reste le mot juste quel que soit le nom de l'app.

## Construction

| Commande | Ce qu'elle fait |
|---|---|
| `make build` | Compilation release, tout avertissement est une erreur |
| `make test` | Lance la suite de tests |
| `make run` | Lance l'app |
| `make icon` | Régénère `Resources/AppIcon.icns` |
| `make package` | Archive l'app dans `build/Quatuor.app` |
| `make sign` | La signe avec un Developer ID, la notarise et agrafe le ticket |
| `make dmg` | Produit le `build/Quatuor-<version>.dmg` notarisé |
| `make shots` | Refait les captures du README (`outils/captures.sh`) |
| `make release-check` | Dit si `build/` est publiable |
| `make lint` | Vérifie la conformité à la charte |
| `make help` | Liste toutes les cibles |

## Compilations GitHub Actions

Chaque push sur `main` (ou lancement manuel du workflow) teste l’app, la compile avec Xcode et une signature Developer ID, puis publie un DMG signé et notarisé comme artefact Actions. Son nom inclut la date UTC de compilation et le hash court du commit. Seul le DMG reçoit le ticket agrafé ; l’app peut avoir besoin d’internet au premier lancement après sa copie depuis l’image.

Configurer ces secrets Actions du dépôt :

- `APPLE_DEVID_APP_CERT_DATA` : le `.p12` Developer ID Application encodé en base64, avec sa clé privée.
- `APPLE_DEVID_APP_CERT_PASS` : le mot de passe de ce `.p12`.
- `APPLE_ID_USER` : l’identifiant Apple pour la notarisation.
- `APPLE_ID_PASS` : le mot de passe spécifique à l’app pour cet identifiant Apple.

L’identifiant d’équipe est déduit du certificat ; aucun compte développeur n’est imposé dans le projet. Ce workflow utilise `make build` : les scripts de distribution Charte externes et l’archive Xcode ne sont pas nécessaires. Télécharger le DMG dans la section **Artifacts** du lancement du workflow.

## Dépendances

- [swift-stem-fission](https://github.com/arraypress/swift-stem-fission) avec [MLX-Swift](https://github.com/ml-explore/mlx-swift). Poids [ArrayPress](https://huggingface.co/arraypress/stems-fission/tree/main/stems-fission-small). [Stem Fission, PupuM2D, ArrayPress, MLX](Quatuor/StemFission-Licenses.txt).
- [LAME](https://lame.sourceforge.io) 3.100 pour l'encodage MP3 (LGPL), construit depuis les sources par `make deps` et lié statiquement.

Tout le reste est en frameworks Apple.

Les captures du README utilisent « Happy Happy HardPopCoreTastic » de Mesostic, versé dans le domaine public ([CC0, Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Happy_Happy_HardPopCoreTastic.ogg)).

## Licence

MIT © 2026 gwenn-ha-dev — voir [LICENSE](./LICENSE).
