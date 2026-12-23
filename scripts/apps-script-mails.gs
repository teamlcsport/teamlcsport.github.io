/**
 * Mails automatiques du site teamlcsport.fr (« Nouvelle commande »), envoyés par le Gmail de Team LC Sport.
 * À installer UNE fois, connecté au compte Google teamlcsport@gmail.com :
 *  1. https://script.google.com › Nouveau projet › le nommer « Mails du site Team LC Sport ».
 *  2. Remplacer tout le contenu par ce fichier.
 *  3. Compléter SUPABASE_URL et SUPABASE_KEY ci-dessous (les mêmes que dans partenaire/commun.js), puis Enregistrer.
 *  4. Roue dentée « Paramètres du projet » › Propriétés du script › Ajouter :
 *       nom : MAIL_CLE   valeur : la clé affichée à la fin du script SQL
 *  5. Revenir à l'éditeur, choisir la fonction « installer », Exécuter, et accepter l'autorisation Google.
 *  Ensuite « envoyer » tourne tout seul toutes les 5 minutes.
 */
const SUPABASE_URL = '';
const SUPABASE_KEY = '';

function rpc_(fn, args) {
  const r = UrlFetchApp.fetch(SUPABASE_URL + '/rest/v1/rpc/' + fn, {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + SUPABASE_KEY }, payload: JSON.stringify(args)
  });
  if (r.getResponseCode() >= 300) throw new Error(fn + ' : ' + r.getContentText());
  const t = r.getContentText();
  return t ? JSON.parse(t) : null;
}

function envoyer() {
  const cle = PropertiesService.getScriptProperties().getProperty('MAIL_CLE');
  if (!cle) throw new Error('Propriété MAIL_CLE manquante (Paramètres du projet › Propriétés du script)');
  (rpc_('tlc_mail_lot', { p_cle: cle }) || []).forEach(m => {
    let erreur = '';
    try { GmailApp.sendEmail(m.a, m.sujet, m.texte, { name: 'Site Team LC Sport' }); }
    catch (e) { erreur = String(e && e.message || e) || 'erreur'; }
    rpc_('tlc_mail_fait', { p_cle: cle, p_id: m.id, p_erreur: erreur });
  });
}

function installer() {
  ScriptApp.getProjectTriggers().filter(t => t.getHandlerFunction() === 'envoyer').forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('envoyer').timeBased().everyMinutes(5).create();
  envoyer();
}
