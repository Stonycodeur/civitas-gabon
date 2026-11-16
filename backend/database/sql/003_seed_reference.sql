-- 003 : référentiel de permissions (cahier 10.3) et de rôles (4.6). Données de référence, pas de données de démonstration.
INSERT INTO iam.permissions(code, family, legal) VALUES
 ('est.create','Établissements',false),('est.update','Établissements',false),('est.suspend','Établissements',false),
 ('est.admins.manage','Établissements',false),('est.settings.manage','Établissements',false),
 ('users.manage','Utilisateurs et droits',false),('roles.manage','Utilisateurs et droits',false),
 ('permissions.grant','Utilisateurs et droits',false),('devices.revoke','Utilisateurs et droits',false),
 ('access.nominative.cross','Utilisateurs et droits',false),
 ('citizens.read','Citoyens',false),('citizens.create','Citoyens',false),('citizens.update','Citoyens',false),
 ('civil.births.create','Naissances',false),('civil.births.review','Naissances',false),
 ('civil.births.approve','Naissances',true),('civil.births.register','Naissances',true),
 ('civil.births.sign','Naissances',true),('civil.births.issue','Naissances',false),
 ('civil.marriages.create','Autres actes',false),('civil.deaths.create','Autres actes',false),
 ('civil.rectifications.request','Autres actes',false),('civil.rectifications.approve','Autres actes',true),
 ('civil.transfers.manage','Autres actes',false),
 ('documents.requests.create','Documents',false),('documents.requests.review','Documents',false),
 ('documents.issue','Documents',false),('files.share','Documents',false),
 ('payments.collect','Paiements',false),('receipts.issue','Paiements',false),
 ('accounting.read','Paiements',false),('accounting.close','Paiements',false),
 ('sync.devices.register','Synchronisation',false),('sync.operations.push','Synchronisation',false),('sync.conflicts.resolve','Synchronisation',false),
 ('export.aggregate','Exports et audit',false),('export.nominative','Exports et audit',false),
 ('audit.read','Exports et audit',false),('national.security.audit','Exports et audit',false),
 ('i18n.manage','Plateforme',false),('deliveries.manage','Plateforme',false),('national.analytics.read','Plateforme',false),
 ('health.certificates.submit','Santé',false);

INSERT INTO iam.roles(code, name) VALUES
 ('SUPER_ADMIN','Super-administrateur'),('ETAB_ADMIN','Administrateur d''établissement'),('OFFICIER_EC','Officier d''état civil'),
 ('AGENT_ADMIN','Agent administratif'),('ARCHIVISTE','Responsable des archives'),('AGENT_FINANCIER','Agent financier'),
 ('AGENT_RELAIS','Agent relais communautaire'),('RESP_TERRITOIRE','Responsable province / département'),
 ('AUDITEUR','Auditeur / analyste sécurité'),('HOPITAL','Hôpital / maternité');

-- SUPER_ADMIN : toute l'administration et la supervision ; AUCUNE permission d'opération d'état civil (civil.*, documents.issue)
-- et donc aucune permission légale par rôle (RG14).
INSERT INTO iam.role_permissions SELECT 'SUPER_ADMIN', code FROM iam.permissions WHERE code NOT LIKE 'civil.%' AND code <> 'documents.issue';
INSERT INTO iam.role_permissions SELECT 'ETAB_ADMIN', c FROM unnest(ARRAY['est.settings.manage','users.manage','roles.manage','devices.revoke','citizens.read','accounting.read','accounting.close','export.aggregate','sync.devices.register','sync.conflicts.resolve','deliveries.manage']) c;
INSERT INTO iam.role_permissions SELECT 'OFFICIER_EC', c FROM unnest(ARRAY['citizens.read','citizens.create','citizens.update','civil.births.create','civil.births.review','civil.births.approve','civil.births.register','civil.births.sign','civil.births.issue','civil.marriages.create','civil.deaths.create','civil.rectifications.request','civil.rectifications.approve','civil.transfers.manage','documents.issue','sync.operations.push','export.aggregate']) c;
INSERT INTO iam.role_permissions SELECT 'AGENT_ADMIN', c FROM unnest(ARRAY['citizens.read','citizens.create','citizens.update','civil.births.create','civil.births.review','civil.marriages.create','civil.deaths.create','civil.rectifications.request','documents.requests.create','documents.requests.review','files.share','sync.operations.push','sync.devices.register']) c;
INSERT INTO iam.role_permissions SELECT 'ARCHIVISTE', c FROM unnest(ARRAY['citizens.read','files.share']) c;
INSERT INTO iam.role_permissions SELECT 'AGENT_FINANCIER', c FROM unnest(ARRAY['payments.collect','receipts.issue','accounting.read']) c;
INSERT INTO iam.role_permissions SELECT 'AGENT_RELAIS', c FROM unnest(ARRAY['civil.births.create','sync.operations.push','sync.devices.register']) c;
INSERT INTO iam.role_permissions SELECT 'RESP_TERRITOIRE', c FROM unnest(ARRAY['export.aggregate','national.analytics.read']) c;
INSERT INTO iam.role_permissions SELECT 'AUDITEUR', c FROM unnest(ARRAY['audit.read','national.security.audit']) c;
INSERT INTO iam.role_permissions SELECT 'HOPITAL', c FROM unnest(ARRAY['health.certificates.submit']) c;
