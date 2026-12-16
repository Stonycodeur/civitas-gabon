<?php

namespace App\Modules\Payment;

/** Passerelle de paiement. Le citoyen règle sur la page SÉCURISÉE du prestataire : aucun PIN, mot de passe ni numéro de carte ne transite ni n'est stocké ici (RG16). */
interface PaymentGateway
{
    public function name(): string;

    /** @return array{provider_ref:string,redirect_url:string} */
    public function initiate(string $reference, int $amountXaf, string $channel): array;
}
