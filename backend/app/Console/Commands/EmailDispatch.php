<?php

namespace App\Console\Commands;

use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Mail\EmailGateway;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;

class EmailDispatch extends Command
{
    protected $signature = 'civitas:email:dispatch {--limit=20}';

    protected $description = 'Envoie les courriels en file (messages et avertissements de la mairie) via la passerelle configurée';

    public function handle(EmailGateway $gw, IntakeCrypto $intake): int
    {
        $sent = 0;
        foreach (DB::select('select * from mun.claim_emails(?)', [(int) $this->option('limit')]) as $m) {
            $ok = false;
            try {
                $ok = $gw->send($intake->open($m->r_to)['email'] ?? $intake->open($m->r_to)['text'] ?? '', $intake->open($m->r_subject)['text'], $intake->open($m->r_body)['text']);
            } catch (\Throwable) { /* 5 tentatives au plus */
            }
            DB::selectOne('select mun.mark_email(?, ?)', [$m->r_id, $ok]);
            $sent += $ok ? 1 : 0;
        }
        $this->info("Courriels envoyés : $sent");

        return self::SUCCESS;
    }
}
