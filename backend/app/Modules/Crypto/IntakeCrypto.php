<?php

namespace App\Modules\Crypto;

/**
 * Chiffrement des dépôts AVANT connexion (USSD, SMS, portail) : à ce stade il n'existe aucun contexte d'établissement pour accéder aux clés par RLS.
 * Une clé de réception dédiée (enveloppée par le KMS, jamais en clair) protège ces dépôts ; l'agent les ré-chiffre avec la clé de l'établissement à la conversion.
 */
final class IntakeCrypto
{
    public function __construct(private Kms $kms, private string $wrappedDekBase64)
    {
        if (base64_decode($wrappedDekBase64, true) === false || $wrappedDekBase64 === '') {
            throw new \InvalidArgumentException('PORTAL_INTAKE_DEK_WRAPPED manquante.');
        }
    }

    private function dek(): string
    {
        return $this->kms->unwrap(base64_decode($this->wrappedDekBase64, true));
    }

    public function seal(array $content): string
    {
        return EnvelopeCrypto::encrypt(EnvelopeCrypto::canonicalJson($content), 'intake', $this->dek(), 0);
    }

    public function open($blob): array
    {
        $raw = is_resource($blob) ? stream_get_contents($blob) : $blob;

        return json_decode(EnvelopeCrypto::decrypt($raw, 'intake', fn (int $v) => $this->dek()), true, 512, JSON_THROW_ON_ERROR);
    }
}
