<?php

namespace App\Modules\Signature;

/** Adapter de signature électronique. En production : prestataire de confiance QUALIFIÉ + HSM (décret en attente de publication, cahier 2.2/2.5). */
interface SignatureProvider
{
    public function name(): string;

    /** @return string référence de signature (opaque) */
    public function sign(string $contentSha256Hex, string $signerId): string;
}
