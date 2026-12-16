<?php

namespace App\Modules\Crypto;

/**
 * ⚠ SIMULATEUR DE DÉVELOPPEMENT : la clé maîtresse vient d'une variable d'environnement. Refusé en production.
 * Aucune cryptographie maison : AES-256-GCM d'OpenSSL.
 */
final class SimulatedKms implements Kms
{
    private string $kek;

    public function __construct(string $kekBase64, bool $production)
    {
        if ($production) {
            throw new \RuntimeException('Le KMS simulé est interdit en production : raccorder le KMS/HSM réel.');
        }
        $this->kek = base64_decode($kekBase64, true) ?: '';
        if (strlen($this->kek) !== 32) {
            throw new \InvalidArgumentException('KMS_SIM_KEY doit contenir 32 octets encodés en base64.');
        }
    }

    public function wrap(string $dek): string
    {
        $iv = random_bytes(12);
        $ct = openssl_encrypt($dek, 'aes-256-gcm', $this->kek, OPENSSL_RAW_DATA, $iv, $tag, 'dek-wrap', 16);
        if ($ct === false) {
            throw new \RuntimeException('Échec du chiffrement de la clé de données.');
        }

        return $iv.$tag.$ct;
    }

    public function unwrap(string $wrapped): string
    {
        if (strlen($wrapped) < 28) {
            throw new \RuntimeException('Clé de données invalide.');
        }
        $dek = openssl_decrypt(substr($wrapped, 28), 'aes-256-gcm', $this->kek, OPENSSL_RAW_DATA, substr($wrapped, 0, 12), substr($wrapped, 12, 16), 'dek-wrap');
        if ($dek === false) {
            throw new \RuntimeException('Clé de données altérée ou clé maîtresse incorrecte.');
        }

        return $dek;
    }
}
