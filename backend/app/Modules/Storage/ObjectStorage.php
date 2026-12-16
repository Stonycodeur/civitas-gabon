<?php

namespace App\Modules\Storage;

/** Stockage objet des preuves et archives. En production : adapter S3/MinIO chiffré (non implémenté). */
interface ObjectStorage
{
    public function put(string $key, string $bytes): void;

    public function get(string $key): string;

    public function delete(string $key): void;
}
