<?php

namespace App\Modules\Signature;

/**
 * ⚠ SIMULATEUR DE DÉVELOPPEMENT — ce N'EST PAS une signature électronique qualifiée et n'a AUCUNE valeur juridique.
 * Refusé en production. À remplacer par l'adapter du prestataire agréé.
 */
final class SimulatedSignature implements SignatureProvider
{
    public function __construct(private string $key, bool $production)
    {
        if ($production) {
            throw new \RuntimeException('La signature simulée est interdite en production : raccorder le prestataire de confiance qualifié.');
        }
        if (strlen($key) < 16) {
            throw new \InvalidArgumentException('SIGNATURE_SIM_KEY manquante.');
        }
    }

    public function name(): string
    {
        return 'SIMULATED';
    }

    public function sign(string $contentSha256Hex, string $signerId): string
    {
        return 'SIM-'.hash_hmac('sha256', $contentSha256Hex.'|'.$signerId, $this->key);
    }
}
