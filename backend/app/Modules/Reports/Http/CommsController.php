<?php

namespace App\Modules\Reports\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Portal\OtpService;
use App\Modules\Portal\Phone;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/** Messagerie, courriels et avertissements de la mairie. SMS = gabarits fermés ; courriel = consentement + 3 par jour ; mise en demeure = validation par une seconde personne. */
class CommsController extends Controller
{
    use MapsDatabaseErrors;

    public function __construct(private IntakeCrypto $intake, private OtpService $otp) {}

    private function enc(string $text): string
    {
        return base64_encode($this->intake->seal(['text' => $text]));
    }

    private function accountByPhone(string $phone): ?string
    {
        $p = Phone::normalize($phone);

        return $p ? (DB::selectOne("select id from portal.accounts where phone_hash = decode(?, 'hex')", [$this->otp->phoneHash($p)])->id ?? null) : null;
    }

    /** Écrire au déclarant d'un signalement SANS connaître son identité. */
    public function openReportThread(Request $r, string $reportId)
    {
        $d = $r->validate(['subject' => 'required|string|min:3|max:120', 'body' => 'required|string|max:4000']);

        return $this->guard(function () use ($r, $reportId, $d) {
            $id = DB::selectOne("select mun.open_report_thread(?, ?, decode(?, 'base64')) as id", [$reportId, $d['subject'], $this->enc($d['body'])])->id;
            AuditLogger::log($r, 'mun.thread_opened', 'thread', $id);

            return response()->json(['data' => ['thread_id' => $id]], 201);
        });
    }

    public function openThread(Request $r)
    {
        $d = $r->validate(['phone' => 'required|string|max:25', 'subject' => 'required|string|min:3|max:120', 'body' => 'required|string|max:4000']);
        $acc = $this->accountByPhone($d['phone']);
        if (! $acc) {
            return $this->notFound();
        }

        return $this->guard(function () use ($r, $d, $acc) {
            $id = DB::selectOne("select mun.open_thread(?, ?, 'OTHER', null, decode(?, 'base64')) as id", [$acc, $d['subject'], $this->enc($d['body'])])->id;
            AuditLogger::log($r, 'mun.thread_opened', 'thread', $id);

            return response()->json(['data' => ['thread_id' => $id]], 201);
        });
    }

    public function post(Request $r, string $id)
    {
        $d = $r->validate(['body' => 'required|string|max:4000']);

        return $this->guard(fn () => response()->json(['data' => ['message_id' => DB::selectOne("select mun.agent_post(?, decode(?, 'base64')) as id", [$id, $this->enc($d['body'])])->id]], 201));
    }

    public function close(string $id)
    {
        return $this->guard(function () use ($id) {
            DB::selectOne('select mun.close_thread(?)', [$id]);

            return response()->noContent();
        });
    }

    public function messages(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);

        return $this->guard(fn () => ['data' => array_map(fn ($m) => ['sender' => $m->r_sender, 'text' => $this->intake->open($m->r_body)['text'], 'at' => $m->r_at], DB::select('select * from mun.agent_thread_messages(?, ?)', [$id, $d['motive']]))]);
    }

    public function emailReporter(Request $r, string $reportId)
    {
        $d = $r->validate(['subject' => 'required|string|max:200', 'body' => 'required|string|max:20000']);

        return $this->guard(fn () => response()->json(['data' => ['email_id' => DB::selectOne("select mun.send_report_email(?, decode(?, 'base64'), decode(?, 'base64')) as id", [$reportId, $this->enc($d['subject']), $this->enc($d['body'])])->id]], 202));
    }

    public function draftWarning(Request $r)
    {
        $d = $r->validate(['phone' => 'required|string|max:25', 'level' => 'required|in:INFORMATION,AVERTISSEMENT,MISE_EN_DEMEURE', 'subject' => 'required|string|max:200', 'body' => 'required|string|max:20000',
            'legal_reference' => 'nullable|string|max:300', 'deadline_on' => 'nullable|date_format:Y-m-d']);
        $acc = $this->accountByPhone($d['phone']);
        if (! $acc) {
            return response()->json(['code' => 'DESTINATAIRE_SANS_COMPTE', 'message' => 'Cette personne n\'a pas de compte citoyen : une notification papier est nécessaire.'], 422);
        }

        return $this->guard(function () use ($r, $d, $acc) {
            $id = DB::selectOne("select mun.draft_warning(?, null, ?, decode(?, 'base64'), decode(?, 'base64'), ?, ?) as id", [$acc, $d['level'], $this->enc($d['subject']), $this->enc($d['body']), $d['legal_reference'] ?? null, $d['deadline_on'] ?? null])->id;
            AuditLogger::log($r, 'mun.warning_drafted', 'warning', $id, null, ['level' => $d['level']]);

            return response()->json(['data' => ['warning_id' => $id]], 201);
        });
    }

    public function submitWarning(string $id)
    {
        return $this->guard(function () use ($id) {
            DB::selectOne('select mun.submit_warning_for_approval(?)', [$id]);

            return response()->noContent();
        });
    }

    public function issueWarning(string $id)
    {
        return $this->guard(function () use ($id) {
            DB::selectOne('select mun.issue_warning(?)', [$id]);

            return response()->noContent();
        });
    }

    public function withdrawWarning(Request $r, string $id)
    {
        $d = $r->validate(['reason' => 'required|string|max:2000']);

        return $this->guard(function () use ($id, $d) {
            DB::selectOne("select mun.withdraw_warning(?, decode(?, 'base64'))", [$id, $this->enc($d['reason'])]);

            return response()->noContent();
        });
    }
}
