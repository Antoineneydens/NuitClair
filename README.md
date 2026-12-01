# NuitClair

NuitClair est une application iPhone qui enregistre de courts extraits lorsqu’elle détecte de la parole ou un bruit notable pendant la nuit. L’analyse fonctionne sur l’appareil et l’app ne demande aucun compte.

## Ce que l'application détecte

L’application repère les passages parlés sur l’iPhone, y compris certains chuchotements, et conserve aussi les bruits soutenus qui dépassent nettement le niveau ambiant. Elle atténue les vibrations graves pendant l’analyse. L’onglet « Extraits » indique les passages où la parole a été détectée. L’analyse ne détermine pas qui parle. Un extrait comprend jusqu’à trois secondes avant le déclenchement et jusqu’à 25 secondes après le dernier son détecté par défaut.

Les réglages permettent d’ajuster la sensibilité et de choisir le délai après le dernier son, de 10 à 40 secondes. Chaque extrait dure au maximum 45 secondes. Une fois la nuit terminée, l’onglet « Extraits » permet d’écouter et de supprimer les enregistrements. La forme d’onde aide à repérer les passages forts, et l’amplification facilite l’écoute des passages faibles.

## Lancer sur un iPhone

NuitClair nécessite un iPhone sous iOS 17 ou plus récent et Xcode 26 ou plus récent pour compiler le projet.

1. Clonez le dépôt et ouvrez `NuitClair.xcodeproj`.
2. Dans la cible **NuitClair**, ouvrez **Signing & Capabilities**, activez la signature automatique et sélectionnez votre équipe Apple. Si Xcode signale que `com.local.NuitClair` est déjà pris, utilisez un identifiant de bundle unique.
3. Branchez l’iPhone, sélectionnez-le dans la liste des destinations Xcode, puis lancez l’app avec **⌘R**. Activez le mode développeur sur l’iPhone si Xcode le demande.
4. Dans l’app, touchez **Démarrer la nuit** et autorisez l’accès au microphone.

Le simulateur permet de découvrir l’interface. Utilisez un iPhone pour vérifier la détection au microphone et la capture écran verrouillé.

Avant de dormir, branchez idéalement l’iPhone et posez-le près du lit, microphone dégagé. Appuyez sur **Démarrer la nuit**. L’app peut rester active lorsque l’écran est verrouillé grâce au mode audio en arrière-plan. Si un appel, une autre app ou un changement de microphone arrête l’enregistrement, l’app termine l’extrait en cours et affiche la cause de l’arrêt.

## Confidentialité

Les enregistrements restent sur l’appareil et le dossier des extraits est exclu des sauvegardes iOS. Supprimer un extrait dans l’app supprime son fichier audio local.

Pour signaler un problème, indiquez le modèle d’iPhone, la version d’iOS et les étapes pour le reproduire. Une description des sons suffit pour les problèmes de détection. Gardez vos enregistrements privés.

## Contributeurs

- **OpenAI Codex** — Assistance au développement de la détection de parole, de l’onglet Extraits et de l’amplification à la lecture.
