<?php

namespace App\Modules\Storage;

/**
 * Validation d'un fichier de preuve d'après son CONTENU (octets de tête), jamais d'après le type déclaré par le client :
 * type réel, taille, absence de contenu actif dans les PDF (cahier 10.6), empreinte SHA-256, clé de stockage aléatoire.
 * Non fait : suppression des métadonnées (EXIF : position, appareil) qui identifient le déclarant ; analyse antivirus (ClamAV).
 */
final class EvidenceValidator
{
    public const MAX_BYTES = 52428800;

    private const ACTIVE_PDF = ['/JavaScript', '/JS', '/Launch', '/OpenAction', '/EmbeddedFile', '/RichMedia'];

    public static function sniff(string $bytes): ?string
    {
        return match (true) {
            str_starts_with($bytes, "\xFF\xD8\xFF") => 'image/jpeg',
            str_starts_with($bytes, "\x89PNG\r\n\x1a\n") => 'image/png',
            str_starts_with($bytes, '%PDF-') => 'application/pdf',
            strlen($bytes) >= 12 && substr($bytes, 4, 4) === 'ftyp' => 'video/mp4',
            default => null,
        };
    }

    /** @return array{mime:string,sha256:string,size:int,key:string} */
    public static function validate(string $bytes, string $claimedMime, string $establishmentCode): array
    {
        $size = strlen($bytes);
        if ($size === 0) {
            throw new \InvalidArgumentException('Le fichier est vide.');
        }
        if ($size > self::MAX_BYTES) {
            throw new \InvalidArgumentException('Le fichier dépasse 50 Mo.');
        }
        $real = self::sniff($bytes);
        if ($real === null) {
            throw new \InvalidArgumentException('Ce type de fichier n\'est pas accepté (photo JPEG ou PNG, vidéo MP4, ou PDF).');
        }
        if ($real !== $claimedMime) {
            throw new \InvalidArgumentException('Le type du fichier ne correspond pas à son contenu.');
        }
        if ($real === 'application/pdf') {
            foreach (self::ACTIVE_PDF as $tag) {
                if (str_contains($bytes, $tag)) {
                    throw new \InvalidArgumentException('Ce PDF contient du contenu actif : il est refusé.');
                }
            }
        }
        $code = preg_replace('/[^a-z0-9_]/', '', strtolower($establishmentCode)) ?: 'x';

        return ['mime' => $real, 'sha256' => hash('sha256', $bytes), 'size' => $size, 'key' => 'preuves/'.$code.'/'.bin2hex(random_bytes(16))];   // la clé n'a ni nom de fichier, ni extension
    }
}
