<?php

namespace App\Modules\Mail;

interface EmailGateway
{
    public function send(string $to, string $subject, string $body): bool;
}
