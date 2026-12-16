<?php

namespace App\Modules\Mail;

/** ⚠ SIMULATEUR : aucun courriel réel. Écrit un résumé masqué dans storage/logs/email-simulator.log. Refusé en production (SMTP souverain à raccorder). */
final class SimulatedEmail implements EmailGateway
{
    public function __construct(private string $logFile, bool $production)
    {
        if ($production) {
            throw new \RuntimeException('La passerelle de courriel simulée est interdite en production : raccorder le SMTP.');
        }
    }

    public function send(string $to, string $subject, string $body): bool
    {
        $at = strpos($to, '@');
        $masked = $at === false ? '***' : substr($to, 0, 1).'***'.substr($to, $at);

        return file_put_contents($this->logFile, date('c').' '.$masked.' objet='.strlen($subject).'c corps='.strlen($body)."c\n", FILE_APPEND | LOCK_EX) !== false;   // le contenu n'est jamais journalisé
    }
}
