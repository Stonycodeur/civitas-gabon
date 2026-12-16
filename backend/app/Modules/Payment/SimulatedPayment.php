<?php

namespace App\Modules\Payment;

/** ⚠ SIMULATEUR de développement : aucun paiement réel. Refusé en production (prestataire certifié à raccorder). */
final class SimulatedPayment implements PaymentGateway
{
    public function __construct(bool $production)
    {
        if ($production) {
            throw new \RuntimeException('Le simulateur de paiement est interdit en production : raccorder un prestataire certifié.');
        }
    }

    public function name(): string
    {
        return 'SIMPAY';
    }

    public function initiate(string $reference, int $amountXaf, string $channel): array
    {
        $ref = 'sim-'.bin2hex(random_bytes(8));

        return ['provider_ref' => $ref, 'redirect_url' => '/simulateur-paiement/'.$ref];
    }

    /** Corps et en-têtes d'un retour simulé, signés comme le ferait le prestataire (pour les essais). */
    public static function callback(string $secret, string $providerRef, int $amount, bool $success = true, ?int $now = null): array
    {
        $body = json_encode(['provider' => 'SIMPAY', 'provider_ref' => $providerRef, 'amount_xaf' => $amount, 'currency' => 'XAF', 'status' => $success ? 'SUCCESS' : 'FAILED']);
        $ts = (string) ($now ?? time());

        return ['body' => $body, 'headers' => ['X-Timestamp' => $ts, 'X-Signature' => WebhookSignature::sign($secret, $ts, $body)]];
    }
}
