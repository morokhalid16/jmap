# Modération JMAP

Apple et Google exigent que les signalements soient traités rapidement (objectif : moins de 24 h).
Chaque signalement envoyé depuis l'app est enregistré dans `public.reports` et déclenche un e-mail.

## 1. Mise en place de l'alerte e-mail (une seule fois)

1. **Resend** : crée un compte sur https://resend.com, puis une clé API (*API Keys > Create*).
   Sans domaine vérifié, Resend n'envoie qu'à l'adresse du compte Resend : utilise-la comme `ADMIN_EMAIL`
   pour commencer. Pour un autre expéditeur, vérifie ton domaine puis définis `MAIL_FROM`.
2. **Secrets** : Supabase > *Edge Functions > Secrets*, ajoute :
   - `RESEND_API_KEY` : la clé Resend
   - `ADMIN_EMAIL` : l'adresse qui reçoit les alertes
   - `WEBHOOK_SECRET` : une longue chaîne aléatoire (par ex. le résultat de `openssl rand -hex 32`)
3. **Fonction** : *Edge Functions > Deploy a new function > Via Editor*, nomme-la `notify-report`,
   colle le contenu de `supabase/functions/notify-report/index.ts`, puis déploie.
   Dans les réglages de la fonction, **désactive « Verify JWT »** : c'est l'en-tête secret qui la protège.
4. **Webhook** : *Database > Webhooks > Create a new hook* :
   - Table : `reports`, événement : `Insert`
   - Type : *HTTP Request*, méthode `POST`
   - URL : `https://<ton-projet>.supabase.co/functions/v1/notify-report`
   - En-tête HTTP : `x-webhook-secret` = la même valeur que `WEBHOOK_SECRET`
5. **Test** : signale un profil depuis l'app. L'e-mail doit arriver en quelques secondes.
   Sinon : *Edge Functions > notify-report > Logs*.

## 2. Traiter un signalement

Lis le motif dans l'e-mail, puis, dans *SQL Editor*, selon la gravité (remplace les identifiants) :

```sql
-- Voir les derniers signalements
select * from public.reports order by created_at desc limit 20;

-- Supprimer un message (retrouvé grâce au texte cité dans le signalement)
select id, user_id, body, created_at from public.messages
where activity_id = '<activity_id>' and body ilike '%<extrait>%';
delete from public.messages where id = <id_du_message>;

-- Supprimer un commentaire public (retrouvé grâce au texte cité)
select id, user_id, body, created_at from public.activity_comments
where activity_id = '<activity_id>' and body ilike '%<extrait>%';
delete from public.activity_comments where id = <id_du_commentaire>;

-- Supprimer une activité (participants et discussion partent avec)
delete from public.activities where id = '<activity_id>';

-- Suspendre un membre (il ne peut plus se connecter)
update auth.users set banned_until = 'infinity' where id = '<user_id>';
-- Lever la suspension
update auth.users set banned_until = null where id = '<user_id>';
```

Note : un membre suspendu reste connecté tant que sa session en cours n'a pas expiré (1 h par défaut).
Pour une exclusion immédiate et définitive, supprime son compte :
*Authentication > Users > … > Delete user* (son profil, ses activités et ses messages sont supprimés).
