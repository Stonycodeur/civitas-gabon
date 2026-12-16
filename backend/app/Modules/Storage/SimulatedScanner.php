<?php

namespace App\Modules\Storage;

/** ⚠ SIMULATEUR : ne détecte que le fichier de test EICAR. Refusé en production (adapter ClamAV non implémenté : sans lui, les preuves restent « en attente » = état sûr). */
final class SimulatedScanner implements EvidenceScanner
{
    private const EICAR = 'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*';

    public function __construct(bool $production)
    {
        if ($production) {
            throw new \RuntimeException('L\'analyseur simulé est interdit en production : raccorder ClamAV.');
        }
    }

    public function scan(string $bytes): string
    {
        return str_contains($bytes, self::EICAR) ? 'INFECTED' : 'CLEAN';
    }
}
