<?php

namespace App\Modules\Civil;

use App\Modules\Crypto\EnvelopeCrypto;
use App\Modules\Crypto\KeyRing;

/** Chiffrement du contenu nominatif d'une naissance (partagé par l'API directe et la synchronisation). */
class BirthSealer
{
    public function __construct(private KeyRing $keys) {}

    public static function contentRules(string $prefix = ''): array
    {
        $r = ['child.first_name' => 'required|string|max:100', 'child.last_name' => 'required|string|max:100', 'child.sex' => 'required|in:M,F',
            'child.birth_place' => 'required|string|max:200', 'mother.first_name' => 'required|string|max:100', 'mother.last_name' => 'required|string|max:100',
            'mother.id_number' => 'nullable|string|max:50', 'father' => 'nullable|array', 'father.first_name' => 'required_with:father|string|max:100',
            'father.last_name' => 'required_with:father|string|max:100', 'declarant.first_name' => 'required|string|max:100', 'declarant.last_name' => 'required|string|max:100',
            'declarant.relation' => 'required|string|max:50', 'declarant.phone' => 'nullable|string|max:30', 'witnesses' => 'nullable|array|max:4',
            'witnesses.*.first_name' => 'required|string|max:100', 'witnesses.*.last_name' => 'required|string|max:100'];
        if ($prefix === '') {
            return $r;
        }
        $o = [];
        foreach ($r as $k => $v) {
            $o[$prefix.$k] = $v;
        }

        return $o;
    }

    public function payload(array $d): array
    {
        return array_intersect_key($d, array_flip(['child', 'mother', 'father', 'declarant', 'witnesses']));
    }

    /** @return array{0:string,1:string,2:string} [blob base64, empreinte hex, index aveugle hex] */
    public function seal(string $est, array $content, string $birthDate): array
    {
        [$ver, $dek] = $this->keys->active($est);
        $json = EnvelopeCrypto::canonicalJson($content);
        $secret = base64_decode((string) config('civitas.blind_index_key'), true) ?: '';
        $dup = EnvelopeCrypto::blindIndex($content['child']['last_name'].'|'.$content['child']['first_name'].'|'.$birthDate.'|'.$content['mother']['last_name'], $est, $secret);

        return [base64_encode(EnvelopeCrypto::encrypt($json, 'est:'.$est, $dek, $ver)), hash('sha256', $json), bin2hex($dup)];
    }

    public function open(string $est, $blob): array
    {
        $raw = is_resource($blob) ? stream_get_contents($blob) : $blob;

        return json_decode(EnvelopeCrypto::decrypt($raw, 'est:'.$est, fn (int $v) => $this->keys->forVersion($est, $v)), true, 512, JSON_THROW_ON_ERROR);
    }
}
