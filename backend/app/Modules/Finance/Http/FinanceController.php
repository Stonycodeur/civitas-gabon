<?php

namespace App\Modules\Finance\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Payment\PaymentGateway;
use App\Modules\Payment\WebhookSignature;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/** Caisse, paiements, reçus, comptabilité. Montants, gratuité, idempotence et équilibre des écritures sont imposés par la base. Aucun PIN ni numéro de carte ne passe par ce code (RG16). */
class FinanceController extends Controller
{
    use MapsDatabaseErrors;

    public function __construct(private PaymentGateway $gateway) {}

    public function openRegister(Request $r)
    {
        $d = $r->validate(['opening_float_xaf' => 'required|integer|min:0|max:100000000']);

        return $this->guard(fn () => response()->json(['data' => ['register_id' => DB::selectOne('select fin.open_cash_register(?) as id', [$d['opening_float_xaf']])->id]], 201));
    }

    public function closeRegister(Request $r, string $id)
    {
        $d = $r->validate(['counted_xaf' => 'required|integer|min:0']);

        return $this->guard(function () use ($r, $id, $d) {
            $diff = DB::selectOne('select fin.close_cash_register(?, ?) as d', [$id, $d['counted_xaf']])->d;
            AuditLogger::log($r, 'fin.register_closed', 'cash_register', $id, null, ['difference' => $diff]);

            return ['data' => ['difference_xaf' => $diff]];
        });
    }

    public function collectCash(Request $r)
    {
        $d = $r->validate(['request_id' => 'required|uuid', 'register_id' => 'required|uuid']);

        return $this->guard(function () use ($r, $d) {
            $row = DB::selectOne('select * from fin.collect_cash(?, ?)', [$d['request_id'], $d['register_id']]);
            AuditLogger::log($r, 'fin.cash_collected', 'payment', $row->r_payment);

            return response()->json(['data' => ['payment_id' => $row->r_payment, 'receipt_number' => $row->r_receipt]], 201);
        });
    }

    /** Paiement en ligne : le montant vient du tarif légal, jamais du client. Le citoyen paie sur la page du prestataire. */
    public function initiate(Request $r)
    {
        $d = $r->validate(['request_id' => 'required|uuid', 'channel' => 'required|in:MOBILE_MONEY,CARD,TRANSFER']);
        $q = DB::selectOne('select doc.fee_due(type_code) as fee from doc.requests where id = ?', [$d['request_id']]);
        if (! $q) {
            return $this->notFound();
        }

        return $this->guard(function () use ($r, $d, $q) {
            if (! $q->fee || $q->fee <= 0) {
                return response()->json(['code' => 'ETAT_INVALIDE', 'message' => 'Cette prestation est gratuite : aucun paiement n\'est possible.'], 422);
            }
            $g = $this->gateway->initiate('REQ-'.$d['request_id'], (int) $q->fee, $d['channel']);
            $row = DB::selectOne('select * from fin.initiate_payment(?, ?, ?, ?)', [$d['request_id'], $d['channel'], $this->gateway->name(), $g['provider_ref']]);
            AuditLogger::log($r, 'fin.payment_initiated', 'payment', $row->r_payment);

            return response()->json(['data' => ['payment_id' => $row->r_payment, 'amount_xaf' => $row->r_amount, 'redirect_url' => $g['redirect_url']]], 201);
        });
    }

    /** PUBLIC : retour du prestataire. Authenticité = HMAC-SHA256 + horodatage (5 min) ; montant, devise et idempotence sont revérifiés par la base. */
    public function webhook(Request $r)
    {
        $raw = $r->getContent();
        if (! WebhookSignature::verify((string) config('civitas.payment_webhook_secret'), (string) $r->header('X-Timestamp'), $raw, (string) $r->header('X-Signature'))) {
            return response()->json(['code' => 'REFUSE'], 401);   // réponse générique : on ne dit pas pourquoi
        }
        $d = json_decode($raw, true);
        if (! is_array($d) || ! isset($d['provider'], $d['provider_ref'], $d['amount_xaf'], $d['currency'], $d['status'])) {
            return response()->json(['code' => 'REFUSE'], 422);
        }
        $res = DB::selectOne('select * from fin.confirm_payment_webhook(?, ?, ?, ?, ?)', [$d['provider'], $d['provider_ref'], (int) $d['amount_xaf'], $d['currency'], $d['status'] === 'SUCCESS']);

        return response()->json(['status' => $res->r_status]);   // 200 même en cas de rejet métier : le prestataire ne doit pas réessayer indéfiniment
    }

    /** Reçu à imprimer : le sceau (HMAC applicatif, clé hors base) est posé une seule fois. Ce n'est PAS une signature électronique qualifiée. */
    public function receipt(Request $r, string $id)
    {
        $x = DB::selectOne('select id, number, amount_xaf, verification_code, issued_at from fin.receipts where id = ?', [$id]);
        if (! $x) {
            return $this->notFound();
        }
        $seal = hash_hmac('sha256', $x->number.'|'.$x->amount_xaf.'|'.$x->verification_code, (string) base64_decode((string) config('civitas.receipt_seal_key'), true), true);
        try {
            DB::selectOne("select fin.seal_receipt(?, decode(?, 'hex'))", [$id, bin2hex($seal)]);
        } catch (QueryException $e) {
            if (($e->errorInfo[0] ?? '') !== 'CV005') {
                throw $e;
            }
        }   // déjà scellé : normal à la réimpression

        return ['data' => $x, 'verification_url' => rtrim((string) config('app.url'), '/').'/portail/recu/'.$x->verification_code];   // l'image du QR code n'est pas encore générée
    }

    public function verifyReceipt(string $code)
    {
        $v = DB::selectOne('select * from fin.verify_receipt(?)', [$code]);

        return ['data' => ['authentic' => $v->r_authentic, 'number' => $v->r_number, 'amount_xaf' => $v->r_amount_xaf, 'issued_on' => $v->r_issued_on, 'establishment' => $v->r_establishment]];
    }

    public function trialBalance(Request $r)
    {
        $d = $r->validate(['year' => 'required|integer|between:2000,2200']);

        return $this->guard(fn () => ['data' => DB::select('select * from fin.trial_balance(?, ?)', [$r->user()->establishment_id, $d['year']])]);
    }

    public function closePeriod(Request $r)
    {
        $d = $r->validate(['year' => 'required|integer|between:2000,2200', 'month' => 'required|integer|between:1,12']);

        return $this->guard(fn () => ['data' => ['period_id' => DB::selectOne('select fin.close_period(?, ?, ?) as id', [$r->user()->establishment_id, $d['year'], $d['month']])->id]]);
    }

    public function reverse(Request $r, string $id)
    {
        $d = $r->validate(['label' => 'nullable|string|max:200']);

        return $this->guard(fn () => response()->json(['data' => ['entry_id' => DB::selectOne('select fin.reverse_entry(?, ?) as id', [$id, $d['label'] ?? null])->id]], 201));
    }

    public function remit(Request $r, string $periodId)
    {
        return $this->guard(fn () => ['data' => ['amount_xaf' => DB::selectOne('select fin.create_remittance(?) as a', [$periodId])->a]]);
    }
}
