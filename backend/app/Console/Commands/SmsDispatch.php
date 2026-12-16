<?php

namespace App\Console\Commands;

use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Sms\SmsGateway;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;

class SmsDispatch extends Command
{
    protected $signature = 'civitas:sms:dispatch {--limit=50}';

    protected $description = 'Envoie les SMS en file (accusés et notifications d\'état) via la passerelle configurée';

    public function handle(SmsGateway $gw, IntakeCrypto $intake): int
    {
        $sent = 0;
        foreach (DB::select('select * from ntf.claim_sms(?)', [(int) $this->option('limit')]) as $m) {
            $ok = false;
            try {
                $ok = $gw->send($intake->open($m->r_to_enc)['phone'], $m->r_body);
            } catch (\Throwable) { /* nouvelle tentative au prochain passage (5 maximum) */
            }
            DB::selectOne('select ntf.mark_sms(?, ?)', [$m->r_id, $ok]);
            $sent += $ok ? 1 : 0;
        }
        $this->info("SMS envoyés : $sent");

        return self::SUCCESS;
    }
}
