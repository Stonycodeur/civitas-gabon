<?php

namespace App\Modules\Crypto;

use Illuminate\Support\Facades\DB;

/** Clés de données par établissement : stockées CHIFFRÉES (est.data_keys), jamais en clair. À appeler dans le contexte RLS de la requête. */
class KeyRing
{
    public function __construct(private Kms $kms) {}

    /** @return array{0:int,1:string} [version, clé en clair] */
    public function active(string $establishmentId): array
    {
        $row = DB::selectOne('select version, wrapped_dek from est.data_keys where establishment_id = ? and active order by version desc limit 1', [$establishmentId]);
        if (! $row) {
            $dek = EnvelopeCrypto::newDek();
            DB::insert("insert into est.data_keys(establishment_id, version, wrapped_dek) values (?, 1, decode(?, 'base64'))", [$establishmentId, base64_encode($this->kms->wrap($dek))]);

            return [1, $dek];
        }

        return [$row->version, $this->kms->unwrap(is_resource($row->wrapped_dek) ? stream_get_contents($row->wrapped_dek) : $row->wrapped_dek)];
    }

    public function forVersion(string $establishmentId, int $version): string
    {
        $row = DB::selectOne('select wrapped_dek from est.data_keys where establishment_id = ? and version = ?', [$establishmentId, $version]);
        if (! $row) {
            throw new \RuntimeException('Clé de données introuvable.');
        }

        return $this->kms->unwrap(is_resource($row->wrapped_dek) ? stream_get_contents($row->wrapped_dek) : $row->wrapped_dek);
    }
}
