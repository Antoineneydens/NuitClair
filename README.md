# NuitClair

NuitClair est une petite application iPhone qui écoute pendant une nuit et conserve uniquement les extraits où un son notable a été détecté. Elle fonctionne localement : aucun compte, aucun envoi audio, aucune publicité.

## Ce que l'application détecte

L’application repère les passages parlés sur l’iPhone, y compris certains chuchotements, et conserve aussi les bruits soutenus qui dépassent nettement le niveau ambiant. Elle atténue les vibrations graves pendant l’analyse. L’onglet « Extraits » indique les passages où la parole a été détectée. L’analyse ne détermine pas qui parle. Un extrait comprend jusqu’à trois secondes avant le déclenchement et jusqu’à 25 secondes après le dernier son détecté par défaut.

Les réglages permettent d’ajuster la sensibilité et de choisir le délai après le dernier son, de 10 à 40 secondes. Chaque extrait dure au maximum 45 secondes. L’onglet « Extraits » permet de supprimer les enregistrements et de les écouter une fois la nuit terminée.

## Lancer sur un iPhone

1. Ouvrez `NuitClair.xcodeproj` dans Xcode 26 ou plus récent.
2. Dans le projet, sélectionnez la cible **NuitClair** puis **Signing & Capabilities**. Choisissez votre équipe Apple et remplacez au besoin l'identifiant de bundle `com.local.NuitClair` par un identifiant unique.
3. Branchez l'iPhone, sélectionnez-le dans la liste des destinations Xcode puis cliquez sur Run (⌘R).
4. Autorisez le microphone lors du premier démarrage. Pour une première installation gratuite avec un compte Apple personnel, Xcode peut demander d'activer le mode développeur sur l'iPhone.

Avant de dormir, branchez idéalement l’iPhone et posez-le près du lit, microphone dégagé. Appuyez sur **Démarrer la nuit**. L’app peut rester active lorsque l’écran est verrouillé grâce au mode audio en arrière-plan. Si un appel, une autre app ou un changement de microphone arrête l’enregistrement, l’app termine l’extrait en cours et affiche la cause de l’arrêt.

## Confidentialité

Les enregistrements restent sur l’appareil et le dossier des extraits est exclu des sauvegardes iOS. Supprimer un extrait dans l’app supprime son fichier audio local.

## Contributeurs

- **OpenAI Codex** — Assistance au développement de la détection de parole, de l’onglet Extraits et de l’amplification à la lecture.
