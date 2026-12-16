<?php

namespace App\Console\Commands;

use App\Modules\Core\ContextSeal;
use App\Modules\Storage\EvidenceScanner;
use App\Modules\Storage\ObjectStorage;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;

/** Compte de SERVICE dédié (rôle SERVICE_SCAN, permission reports.scan) : SCAN_SERVICE_USER_ID + SCAN_SERVICE_PATH (son établissement, la base exige la cohérence). */
class EvidenceScan extends Command
{
    protected $signature = 'civitas:evidence:scan {--limit=50}';

    protected $description = 'Analyse les preuves déposées par les citoyens (antivirus) ; sans analyse, une preuve reste inaccessible';

    public function handle(EvidenceScanner $scanner, ObjectStorage $storage): int
    {
        $uid = (string) config('civitas.scan_service_user_id');
        $path = (string) config('civitas.scan_service_path');
        if ($uid === '' || $path === '') {
            $this->error('SCAN_SERVICE_USER_ID et SCAN_SERVICE_PATH sont requis.');

            return self::FAILURE;
        }
        $n = 0;
        DB::transaction(function () use ($uid, $path, $scanner, $storage, &$n) {
            DB::select("select set_config('app.est_path', ?, true)", [$path]);
            DB::select("select set_config('app.user_id', ?, true)", [$uid]);
            DB::select("select set_config('app.ctx_sig', ?, true)", [ContextSeal::sign((string) config('civitas.ctx_secret'), $path, $uid, false)]);
            foreach (DB::select('select * from mun.pending_evidence(?)', [(int) $this->option('limit')]) as $e) {
                try {
                    $res = $scanner->scan($storage->get($e->r_storage_key));
                } catch (\Throwable) {
                    continue;
                }   // fichier illisible : reste « en attente »
                DB::selectOne('select mun.set_evidence_av(?, ?)', [$e->r_id, $res]);
                $n++;
            }
        });
        $this->info("Preuves analysées : $n");

        return self::SUCCESS;
    }
}
