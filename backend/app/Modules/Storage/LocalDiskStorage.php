<?php

namespace App\Modules\Storage;

/** ⚠ Adapter de DÉVELOPPEMENT (disque local, non chiffré). Refusé en production. Aucune traversée de chemin possible. */
final class LocalDiskStorage implements ObjectStorage
{
    public function __construct(private string $base, bool $production)
    {
        if ($production) {
            throw new \RuntimeException('Le stockage sur disque local est interdit en production : raccorder le stockage objet chiffré.');
        }
        if (! is_dir($base) && ! mkdir($base, 0700, true) && ! is_dir($base)) {
            throw new \RuntimeException('Dossier de stockage inaccessible.');
        }
        $this->base = rtrim((string) realpath($base), '/');
    }

    private function path(string $key): string
    {
        if (! preg_match('#^[a-z0-9/_-]{10,200}$#', $key) || str_contains($key, '..') || str_contains($key, '//') || str_starts_with($key, '/')) {
            throw new \InvalidArgumentException('Clé de stockage invalide.');
        }

        return $this->base.'/'.$key;
    }

    public function put(string $key, string $bytes): void
    {
        $p = $this->path($key);
        $dir = dirname($p);
        if (! is_dir($dir) && ! mkdir($dir, 0700, true) && ! is_dir($dir)) {
            throw new \RuntimeException('Écriture impossible.');
        }
        if (file_exists($p)) {
            throw new \RuntimeException('Cet objet existe déjà (un objet n\'est jamais écrasé).');
        }
        if (file_put_contents($p, $bytes, LOCK_EX) === false) {
            throw new \RuntimeException('Écriture impossible.');
        }
        chmod($p, 0600);
    }

    public function get(string $key): string
    {
        $p = $this->path($key);
        $b = is_file($p) ? file_get_contents($p) : false;
        if ($b === false) {
            throw new \RuntimeException('Objet introuvable.');
        }

        return $b;
    }

    public function delete(string $key): void
    {
        $p = $this->path($key);
        if (is_file($p)) {
            unlink($p);
        }
    }
}
