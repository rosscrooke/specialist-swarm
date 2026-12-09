# Contrat front ↔ back (provisoire, avant le BFF)

L'app macOS parle directement à l'API Claude Managed Agents, comme `run_deal_desk.py` :

| Besoin de l'app | Appel |
|---|---|
| Liste des discussions (colonne gauche) | sessions du coordinateur |
| Nouvelle discussion | création de session (`agent` = coordinateur, `environment_id`) |
| Historique | événements passés de la session |
| Message + réponse en direct | flux SSE ouvert, puis envoi d'un `user.message` ; fin sur `session.status_idle` |

Réglages côté app : clé API, ID du coordinateur (`.coordinator_id`), ID d'environnement (`.environment_id`).

## Ce que l'app attend du coordinateur

Quand une réponse contient un tri de mails, le coordinateur ajoute un bloc de code `pigeon-triage` contenant un tableau JSON. L'app l'affiche sous forme de carte dans le chat et dans le visualiseur de droite.

````
```pigeon-triage
[
  {
    "id": "m1",
    "from": "alice@client.com",
    "subject": "Devis Q1",
    "receivedAt": "2026-12-09T08:12:00Z",
    "snippet": "…",
    "action": "reply",
    "priority": 3,
    "reason": "Le client attend une réponse avant vendredi",
    "draftReply": "Bonjour Alice, …"
  }
]
```
````

- `action` : `reply` (à répondre) · `review` (à relire par un humain) · `archive` · `delete` (spam/bruit) · `other`
- `priority` : `0` basse · `1` normale · `2` haute · `3` urgente
- Champs optionnels : `receivedAt` (ISO 8601), `snippet`, `reason`, `draftReply`

Les actions du visualiseur (« Envoyer la réponse », « Supprimer », …) sont envoyées au coordinateur comme messages en langage naturel qui citent l'`id` du mail.
