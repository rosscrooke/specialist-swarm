# Contrat front ↔ back

L'app macOS parle au serveur FastAPI de l'équipe back (`uv run pigeon serve`, par défaut `http://127.0.0.1:8000`).
Source : plan V0 du back (branche `v0-swarm-design`, `docs/superpowers/plans/2026-12-09-pigeon-v0.md`, tâches 2, 8, 9 et 10).
Le jeton Gmail et la clé Anthropic restent sur le serveur, jamais dans l'app.

| Écran de l'app | Endpoint |
|---|---|
| Résumé du jour | `GET /digest/today` → `{run_id, finished_at, digest, flagged: [MailOut]}` (404 = aucun tri) |
| Importants / Catégories | `GET /mails?flagged=&category=` → `[MailOut]` |
| À répondre | `GET /mails` filtré côté app sur `decision.needs_reply` |
| Message | `GET /mails/{id}` → `MailDetailOut` (avec `body`) |
| À approuver | `GET /approvals`, `POST /approvals/{id}` `{approve}` |
| Journal | `GET /actions?limit=` |
| Bouton « Trier » | `POST /runs` `{dry_run}` → `RunSummary` |
| Assistant de réponse | `POST /mails/{id}/chat` `{message}` → texte en flux (`text/plain`) ; le brouillon est entre `<draft>…</draft>` |
| Enregistrer le brouillon | `POST /mails/{id}/draft` `{body}` → `{draft_id}` (jamais d'envoi) |
| Assistant général (panneau de droite, mode « Général ») | `POST /chat` `{message, mail_id: null}` → texte en flux : **à ajouter côté back** (hors plan V0) |
| Envoyer la réponse | `POST /mails/{id}/send` `{body}` → `{message_id}` : **à ajouter côté back** (hors plan V0) |

Le modèle Swift (`app/PigeonKit/Sources/PigeonCore/Models.swift`) reprend `Category`, `Decision`, `MailItem`, `Approval`, `RunSummary`.

## Points que le plan ne fixe pas (hypothèses de l'app, à confirmer par le back)

- `MailOut` = champs de `MailItem` sans `body`, plus `decision` (objet `Decision` ou `null`).
- `GET /actions` : champs de `ActionRecord` non définis. L'app lit `id`, `mail_id`, `action`, `status`, `detail`, et la date dans `created_at`, `at` ou `timestamp`.
- Dates pydantic en ISO 8601. Une date sans fuseau est lue en UTC.
- Il n'y a pas de filtre `needs_reply` côté serveur : l'app filtre elle-même.
- Une `category` inconnue est lue comme `other`. `run_id` peut être une chaîne ou un entier.
- Pas d'authentification ni de préfixe `/api`.
- Approbation par lots : pas d'endpoint groupé, l'app envoie un `POST /approvals/{id}` par décision, en parallèle. Un `POST /approvals/batch` `{ids, approve}` serait plus rapide.

## Autonomie (pilote automatique côté app)

L'app approuve seule les décisions en attente qui respectent les règles de Réglages → Autonomie : seuil de confiance (90 % par défaut pour les suppressions), catégories protégées, priorité protégée. Pour une décision, la confiance retenue est la plus basse des deux : `triage_ad_confidence` ou `verifier_ad_confidence`.
Limite : l'app doit être ouverte. Il faudrait que le serveur applique ces règles lui-même après chaque `pigeon run`, par exemple avec un `auto_delete_threshold` dans `Settings` et une route `GET/PUT /policy` pour que l'app les modifie.

## Envoi des réponses (demande produit, hors plan V0)

Le plan V0 prévoit « brouillons seulement, jamais d'envoi ». Le produit veut pouvoir envoyer. L'app appelle donc :

`POST /mails/{id}/send` avec `{"body": "…"}` → `{"message_id": "…"}`

Comportement attendu :
- La réponse part dans le fil du mail (`In-Reply-To`, `References`, `threadId`), comme `create_draft`.
- Envoi par `users.messages.send`, couvert par le scope `gmail.compose` déjà demandé.
- `404` avec `detail` = mail inconnu, `502` si Gmail échoue. Une entrée `send_reply` est ajoutée dans `action_log`.

L'app laisse 5 s pour annuler l'envoi avant d'appeler la route. Tant que la route n'existe pas, l'app affiche « L'envoi n'est pas encore disponible sur le serveur Pigeon ».

## Assistant général (demande produit, hors plan V0)

Le panneau de droite est toujours ouvert. En mode « Général », on y pose des questions sur toute la boîte : résumé, corbeille, ce qu'on peut supprimer, ce qui attend une réponse. On agit aussi depuis la réponse.

`POST /chat` avec `{"message": "…", "mail_id": null}` → `text/plain` en flux, comme `/mails/{id}/chat`.

- Côté serveur : un agent qui a accès en lecture au store (mails, décisions, approbations, `action_log`). Il ne fait aucune action lui-même.
- La réponse peut se terminer par un bloc qui affiche des cartes d'action dans l'app :

````
```pigeon-ui
{"mail_ids": ["m1", "m2"], "approval_ids": [3]}
```
````

- L'app affiche le bloc sous forme de cartes et ne montre jamais le JSON. Les actions passent par les routes existantes : `POST /approvals/{id}`, et pour répondre, `/mails/{id}/chat` puis `/send` ou `/draft`.
