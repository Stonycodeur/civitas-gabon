<?php

// Les tests s'exécutent contre un VRAI PostgreSQL avec le VRAI compte applicatif (jamais de SQLite, jamais de contournement RLS).
// Base préparée par infra/scripts/db-init.sh + php artisan migrate --database=migrator.
// Seule la remise à zéro et les vérifications hors RLS utilisent la connexion « testadmin » (superutilisateur de TEST, jamais en exploitation).
use Illuminate\Foundation\Testing\TestCase;
use Illuminate\Support\Facades\DB;

pest()->extend(TestCase::class)->beforeEach(function () {
    abort_unless(app()->environment('testing'), 500, 'Remise à zéro interdite hors environnement de test.');
    config(['database.connections.testadmin' => array_merge(config('database.connections.pgsql'), [
        'username' => env('TEST_SUPER_USER'), 'password' => env('TEST_SUPER_PW')])]);
    DB::connection('testadmin')->unprepared("SET session_replication_role = replica;
      TRUNCATE iam.refresh_tokens, iam.access_tokens, iam.webauthn_credentials, iam.devices, iam.legal_habilitations, iam.user_permissions, iam.user_roles, iam.users,
               est.installation, est.establishments, geo.territories, audit.logs CASCADE;
      UPDATE audit.chain_head SET last_pos = 0, last_hash = decode('00','hex');");
})->in('Feature');
