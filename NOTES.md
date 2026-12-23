# teamlcsport.fr – notes

- `index.html` : site vitrine. `partenaire/` : accès partenaire (clubs, studios, entreprises : ne pas écrire « club » dans les pages). `admin/` : espace admin des commandes. `partenaire/commun.js` + `commun.css` : partie commune.
- **Données** : projet Supabase propre à Team LC Sport (séparé de celui du Comité). Adresse et clé publique dans `partenaire/commun.js` ; tant qu'elles sont vides, les deux pages affichent « en préparation ».
- `sql/supabase-partenaires.sql` : tout le script (tables et fonctions `tlc_`), relançable. Clément le lance lui-même dans Supabase › SQL Editor. Tables fermées, accès seulement par les fonctions avec jeton de session.
- **Statuts, par ligne de commande** : reçue → validée → commandée → préparée → livrée (ou annulée). Le club peut annuler tant que rien n'est validé.
- « À commander » = lignes validées, regroupées par fournisseur puis référence + couleur (code) + tailles. « Préparation » = lignes commandées ou préparées, par club, avec personnalisations.
- **Mail « Nouvelle commande »** : file `tlc_mails`, envoyée toutes les 5 min par `scripts/apps-script-mails.gs` (compte Google teamlcsport@gmail.com, propriété `MAIL_CLE`).
- Dépôt public : ne jamais y mettre mot de passe, MAIL_CLE, prix d'achat ou données des clubs.
- À faire à l'activation : remplir `commun.js`, tester une commande réelle, ajouter le lien « Accès partenaire » sur l'accueil.
