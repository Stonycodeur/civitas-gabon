<?php

namespace App\Modules\Sms;

/**
 * ⚠ SIMULATEUR de développement : aucun SMS n'est réellement envoyé. Écrit dans storage/logs/sms-simulator.log (numéro masqué). Refusé en production.
 */
final class SimulatedSms implements SmsGateway
{
    public function __construct(private string $logFile, bool $production)
    {
        if ($production) {
            throw new \RuntimeException('La passerelle SMS simulée est interdite en production : raccorder un opérateur.');
        }
    }

    public function send(string $toE164, string $body): bool
    {
        $masked = substr($toE164, 0, 5).str_repeat('*', max(0, strlen($toE164) - 7)).substr($toE164, -2);

        return file_put_contents($this->logFile, date('c').' '.$masked.' '.$body."\n", FILE_APPEND | LOCK_EX) !== false;
    }
}
