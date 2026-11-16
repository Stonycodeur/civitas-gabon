# Architecture (synthèse, cahier chap. 6–7)
- Trois niveaux : national (API centrale, PostgreSQL, Filament, S3, HSM), établissement (serveur local), terminal (Flutter/PWA/kiosque).
- Monolithe modulaire Laravel par domaines : iam, geo, est, civil, doc, arch, fin, hr, mun, sync, audit, cfg, fm, ntf.
- Double verrou d'isolation : policies Laravel + RLS PostgreSQL (activée, forcée, échec fermé ; ltree sur le chemin hiérarchique).
- Synchronisation par opérations signées (outbox/inbox, idempotence, anti-rejeu, conflits, quarantaine) ; LWW interdit pour l'état civil.
- Services périphériques en adapters : USSD/SMS, paiement, signature, notifications (simulateurs en dev).
