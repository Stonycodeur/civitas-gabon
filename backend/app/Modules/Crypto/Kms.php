<?php

namespace App\Modules\Crypto;

/** Gestion de la clé maîtresse. En production : adapter vers le KMS/HSM national (décision humaine, cahier 18.2). */
interface Kms
{
    public function wrap(string $dek): string;

    public function unwrap(string $wrapped): string;
}
