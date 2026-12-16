<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;

// Les migrations s'exécutent avec le compte DISTINCT civitas_migrator (connexion « migrator »),
// jamais avec le compte applicatif : php artisan migrate --database=migrator
return new class extends Migration
{
    private array $files = ['001_base', '002_security', '003_seed_reference', '004_grants', '005_civil', '006_documents', '007_sync', '008_portal', '009_civil_events', '010_finance', '011_reports', '012_context_seal'];

    public function up(): void
    {
        foreach ($this->files as $f) {
            DB::connection('migrator')->unprepared(file_get_contents(database_path("sql/$f.sql")));
        }
    }

    public function down(): void
    {
        throw new RuntimeException('Migration irréversible : le socle d\'identité et d\'audit ne se défait pas.');
    }
};
