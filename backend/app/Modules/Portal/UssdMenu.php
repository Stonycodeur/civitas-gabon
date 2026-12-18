<?php

namespace App\Modules\Portal;

/**
 * Menu USSD SANS ÉTAT : l'opérateur renvoie le texte cumulé (« 1*2*15112026… »), la réponse se déduit entièrement de ce texte.
 * Fonction pure (aucune base, aucun réseau) : testable seule. Écrans ≤ 182 caractères, ASCII (compatibilité GSM-7).
 * Une pré-déclaration n'est JAMAIS un acte (RG10) : elle sera vérifiée par un agent puis un officier habilité.
 */
final class UssdMenu
{
    public const MAX_SCREEN = 182;

    private const NAME = "/^[A-Za-z][A-Za-z' -]{1,49}$/";

    /**
     * @param  list<array{id:string,name:string}>  $communes  établissements actifs proposés (8 maximum affichés)
     * @return array{message:string,end:bool,submission:?array<string,string>,track:?string}
     */
    public static function respond(string $text, array $communes, ?\DateTimeImmutable $today = null): array
    {
        $today ??= new \DateTimeImmutable('today');
        $in = $text === '' ? [] : explode('*', $text);
        $communes = array_slice(array_values($communes), 0, 8);
        $con = fn (string $m) => self::out($m, false);
        $end = fn (string $m) => self::out($m, true);

        if ($in === []) {
            return $con("CIVITAS Etat civil\n1. Declarer une naissance\n2. Suivre un dossier\n3. Aide");
        }
        switch ($in[0]) {
            case '3': return $end("Rendez-vous a la mairie ou aupres d'un agent relais. Aucun paiement n'est demande pour declarer une naissance.");
            case '2':
                if (count($in) === 1) {
                    return $con('Numero de dossier ?');
                }
                $ref = strtoupper(trim($in[1]));

                return preg_match('/^[A-Z0-9-]{5,40}$/', $ref) ? self::out('Recherche en cours', true, null, $ref) : $end('Numero invalide. Recomposez et reessayez.');
            case '1': break;
            default: return $end('Choix invalide. Recomposez.');
        }
        if ($communes === []) {
            return $end('Service momentanement indisponible. Presentez-vous a la mairie.');
        }
        $n = count($in);
        if ($n === 1) {
            $lines = ['Commune ?'];
            foreach ($communes as $i => $c) {
                $lines[] = ($i + 1).'. '.self::clip($c['name'], 22);
            }

            return $con(implode("\n", $lines));
        }
        $k = $in[1];
        if (! ctype_digit($k) || (int) $k < 1 || (int) $k > count($communes)) {
            return $end('Choix invalide. Recomposez.');
        }
        if ($n === 2) {
            return $con('Date de naissance (JJMMAAAA)');
        }
        $birth = self::parseDate($in[2], $today);
        if (is_string($birth)) {
            return $end($birth);
        }
        if ($n === 3) {
            return $con("Nom de famille de l'enfant");
        }
        if (! preg_match(self::NAME, trim($in[3]))) {
            return $end('Nom invalide (lettres seulement). Recomposez.');
        }
        if ($n === 4) {
            return $con("Prenom de l'enfant");
        }
        if (! preg_match(self::NAME, trim($in[4]))) {
            return $end('Prenom invalide (lettres seulement). Recomposez.');
        }
        if ($n === 5) {
            return $con('Nom de famille de la mere');
        }
        if (! preg_match(self::NAME, trim($in[5]))) {
            return $end('Nom invalide (lettres seulement). Recomposez.');
        }
        [$ln, $fn, $mn] = [strtoupper(trim($in[3])), strtoupper(trim($in[4])), strtoupper(trim($in[5]))];
        if ($n === 6) {
            return $con('Confirmer ?'."\n".self::clip($ln, 20).' '.self::clip($fn, 20)."\nne(e) le ".$birth->format('d/m/Y')."\nMere: ".self::clip($mn, 20)."\n1. Oui\n2. Non");
        }
        if ($n === 7 && $in[6] === '1') {
            return self::out('Enregistrement en cours', true, ['establishment_id' => $communes[(int) $k - 1]['id'], 'birth_date' => $birth->format('Y-m-d'),
                'child_last_name' => $ln, 'child_first_name' => $fn, 'mother_last_name' => $mn]);
        }

        return $end($n === 7 && $in[6] === '2' ? "Annule. Rien n'a ete enregistre." : 'Choix invalide. Recomposez.');
    }

    /** @return \DateTimeImmutable|string date, ou message de fin */
    private static function parseDate(string $s, \DateTimeImmutable $today): \DateTimeImmutable|string
    {
        if (! preg_match('/^(\d{2})(\d{2})(\d{4})$/', trim($s), $m) || ! checkdate((int) $m[2], (int) $m[1], (int) $m[3])) {
            return 'Date invalide. Recomposez (JJMMAAAA).';
        }
        $d = new \DateTimeImmutable(sprintf('%04d-%02d-%02d', $m[3], $m[2], $m[1]));
        if ($d > $today) {
            return 'La date ne peut pas etre dans le futur. Recomposez.';
        }
        if ($d < $today->modify('-365 days')) {
            return 'Cette naissance doit etre declaree directement a la mairie.';
        }

        return $d;
    }

    private static function clip(string $s, int $n): string
    {
        return strlen($s) > $n ? substr($s, 0, $n) : $s;
    }

    /**
     * @param  ?array<string,string>  $submission
     * @return array{message:string,end:bool,submission:?array<string,string>,track:?string}
     */
    private static function out(string $m, bool $end, ?array $submission = null, ?string $track = null): array
    {
        return ['message' => $m, 'end' => $end, 'submission' => $submission, 'track' => $track];
    }

    /** Format de réponse attendu par la passerelle (convention « CON/END » : à confirmer avec chaque opérateur). */
    public static function wire(array $r): string
    {
        return ($r['end'] ? 'END ' : 'CON ').$r['message'];
    }
}
