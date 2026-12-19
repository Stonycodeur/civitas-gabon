<?php

namespace App\Modules\Storage;

interface EvidenceScanner
{
    /** @return string 'CLEAN' | 'INFECTED' */
    public function scan(string $bytes): string;
}
