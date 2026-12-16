<?php

namespace App\Modules\Sync;

/**
 * Signature des opérations par l'appareil : Ed25519 (libsodium, aucune cryptographie maison).
 * Le format canonique ci-dessous est partagé BIT À BIT avec le client Flutter (vecteurs : docs/sync-test-vectors.json).
 */
final class DeviceSignature
{
    public const VERSION = 'CIVITAS-OP-V1';

    /** JSON canonique : clés triées (ordre des octets), sans espace, UTF-8 non échappé. */
    public static function canonicalJson(mixed $v): string
    {
        $sort = function ($x) use (&$sort) {
            if (is_array($x)) {
                $list = array_is_list($x);
                $x = array_map($sort, $x);
                if (! $list) {
                    ksort($x, SORT_STRING);
                }
            }

            return $x;
        };

        return json_encode($sort($v), JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR | JSON_PRESERVE_ZERO_FRACTION);
    }

    public static function canonical(array $op): string
    {
        return implode("\n", [
            self::VERSION, $op['op_id'], $op['device_id'], $op['idempotency_key'], $op['nonce'], $op['client_ts'], $op['action'],
            $op['entity_id'] ?? '-', isset($op['base_version']) ? (string) $op['base_version'] : '-',
            self::payloadSha256($op['payload'] ?? []),
        ]);
    }

    /** Le payload est TOUJOURS un objet JSON : un tableau PHP vide doit donner « {} » (comme côté Dart), jamais « [] ». */
    public static function payloadSha256(array|object $payload): string
    {
        if (is_array($payload) && $payload === []) {
            $payload = new \stdClass;
        }

        return hash('sha256', self::canonicalJson($payload));
    }

    public static function sign(string $canonical, string $secretKey): string
    {
        return sodium_crypto_sign_detached($canonical, $secretKey);
    }

    public static function verify(string $publicKey, string $canonical, string $signature): bool
    {
        if (strlen($publicKey) !== SODIUM_CRYPTO_SIGN_PUBLICKEYBYTES || strlen($signature) !== SODIUM_CRYPTO_SIGN_BYTES) {
            return false;
        }

        return sodium_crypto_sign_verify_detached($signature, $canonical, $publicKey);
    }
}
