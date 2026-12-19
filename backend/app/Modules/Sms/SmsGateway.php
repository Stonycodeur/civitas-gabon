<?php

namespace App\Modules\Sms;

/** Passerelle SMS vers les opérateurs (conventions à signer dès le cadrage, cahier 18.2). */
interface SmsGateway
{
    public function send(string $toE164, string $body): bool;
}
