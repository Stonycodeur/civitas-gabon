<?php

namespace App\Modules\Crypto;

/** Chiffrement générique du contenu nominatif par la clé de l'établissement (AAD = « est:<id> »). Utilisé par les modules autres que la naissance. */
class ContentVault
{
    public function __construct(private KeyRing $keys) {}

    /** @return string blob chiffré encodé en base64 */
    public function seal(string $est, array|string $content): string
    {
        [$ver, $dek] = $this->keys->active($est);

        return base64_encode(EnvelopeCrypto::encrypt(is_array($content) ? EnvelopeCrypto::canonicalJson($content) : $content, 'est:'.$est, $dek, $ver));
    }

    public static function sha256(array $content): string
    {
        return hash('sha256', EnvelopeCrypto::canonicalJson($content));
    }

    public function blind(string $est, string $value): string
    {
        return bin2hex(EnvelopeCrypto::blindIndex($value, $est, base64_decode((string) config('civitas.blind_index_key'), true) ?: ''));
    }

    public function open(string $est, $blob): array
    {
        $raw = is_resource($blob) ? stream_get_contents($blob) : $blob;

        return json_decode(EnvelopeCrypto::decrypt($raw, 'est:'.$est, fn (int $v) => $this->keys->forVersion($est, $v)), true, 512, JSON_THROW_ON_ERROR);
    }
}
