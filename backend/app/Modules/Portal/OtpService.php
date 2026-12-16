<?php

namespace App\Modules\Portal;

use App\Modules\Sms\SmsGateway;
use Illuminate\Support\Facades\DB;

/** Code à usage unique par SMS : le code n'est jamais stocké (HMAC lié au numéro) ; limitation, expiration et verrouillage sont appliqués par la base. */
class OtpService
{
    public function __construct(private SmsGateway $sms) {}

    private function key(): string
    {
        return base64_decode((string) config('civitas.otp_hmac_key'), true) ?: '';
    }

    private function codeHash(string $phone, string $code): string
    {
        return hash_hmac('sha256', $phone.'|'.$code, $this->key());
    }

    public function phoneHash(string $phone): string
    {
        return bin2hex(Phone::hash($phone, base64_decode((string) config('civitas.phone_hash_key'), true) ?: ''));
    }

    /** @return string OK | TROP_DE_DEMANDES | SERVICE_OCCUPE */
    public function request(string $phone): string
    {
        $code = str_pad((string) random_int(0, 999999), 6, '0', STR_PAD_LEFT);
        $st = DB::selectOne("select portal.request_otp(decode(?, 'hex'), decode(?, 'hex')) as s", [$this->phoneHash($phone), $this->codeHash($phone, $code)])->s;
        if ($st === 'OK') {
            $this->sms->send($phone, "CIVITAS: code $code. Valable 10 min. Ne le communiquez a personne.");
        }

        return $st;
    }

    /** @return array{status:string,account:?string} */
    public function verify(string $phone, string $code): array
    {
        $r = DB::selectOne("select * from portal.verify_otp(decode(?, 'hex'), decode(?, 'hex'))", [$this->phoneHash($phone), $this->codeHash($phone, preg_replace('/\D/', '', $code) ?? '')]);

        return ['status' => $r->r_status, 'account' => $r->r_account];
    }
}
