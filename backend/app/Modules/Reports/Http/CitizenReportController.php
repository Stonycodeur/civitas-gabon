<?php

namespace App\Modules\Reports\Http;

use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Geo\GeoLink;
use App\Modules\Portal\OtpService;
use App\Modules\Storage\EvidenceValidator;
use App\Modules\Storage\ObjectStorage;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/**
 * Espace « Signaler un problème » du portail citoyen : insalubrité, voirie, éclairage, nuisances, abus… relevant de la mairie.
 * Une PREUVE (photo, vidéo ou PDF) est obligatoire pour envoyer ; la localisation (GPS du téléphone) mène la mairie sur place ; messagerie, avertissements et courriel dans le même espace.
 * ⚠ Non exécuté ni rendu dans l'environnement de génération : à valider en recette (parcours, WCAG 2.2 AA, téléphones d'entrée de gamme, 2G/3G).
 */
class CitizenReportController extends Controller
{
    public function __construct(private IntakeCrypto $intake, private OtpService $otp, private ObjectStorage $storage) {}

    private function token(Request $r): ?string
    {
        $t = $r->cookie('civitas_portal');

        return is_string($t) && strlen($t) === 64 ? hash('sha256', $t) : null;
    }

    private function citizen(Request $r): ?object
    {
        $h = $this->token($r);

        return $h ? (DB::selectOne("select * from portal.authenticate(decode(?, 'hex'))", [$h]) ?: null) : null;
    }

    private function page(string $v, array $d = [])
    {
        return view("portail.signalements.$v", $d + ['kiosk' => (bool) config('civitas.kiosk')]);
    }

    /** Messages de la base : en français, adaptés au citoyen ; toute autre erreur est relancée (jamais masquée). */
    private function run(callable $f)
    {
        try {
            return $f();
        } catch (QueryException $e) {
            $s = $e->errorInfo[0] ?? '';
            if (! in_array($s, ['CV001', 'CV002', 'CV004', 'CV005', 'CV006', '42501', '23514'], true)) {
                throw $e;
            }
            $msg = preg_match('/ERROR:\s+(.+?)(\n|$)/', $e->errorInfo[2] ?? '', $m) ? $m[1] : 'Opération impossible.';
            if (str_contains($msg, 'permission denied')) {
                throw $e;
            }

            return back()->withErrors(['form' => $s === '42501' ? 'Élément introuvable.' : $msg])->withInput();
        }
    }

    private function sealed(string $text): string
    {
        return base64_encode($this->intake->seal(['text' => $text]));
    }

    public function index(Request $r)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->page('liste', ['reports' => DB::select("select * from portal.my_reports(decode(?, 'hex'))", [$this->token($r)]), 'sent' => session('sent')]);
    }

    public function create(Request $r)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->page('nouveau', ['categories' => DB::select('select code, label, grp, requires_location from mun.report_categories order by grp, label')]);
    }

    public function store(Request $r)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }
        $d = $r->validate(['category' => 'required|string|max:40', 'description' => 'required|string|min:10|max:4000', 'latitude' => 'nullable|numeric|between:-90,90', 'longitude' => 'nullable|numeric|between:-180,180',
            'accuracy_m' => 'nullable|integer|between:0,100000', 'location_note' => 'nullable|string|max:300'],
            ['description.required' => 'Décrivez le problème en quelques phrases.', 'description.min' => 'Décrivez le problème en quelques phrases (10 caractères au moins).']);
        if (($d['latitude'] ?? null) !== null && ($d['longitude'] ?? null) !== null && ! GeoLink::valid((float) $d['latitude'], (float) $d['longitude'])) {
            return back()->withErrors(['form' => 'Cette position est en dehors du Gabon.'])->withInput();
        }

        return $this->run(function () use ($r, $d) {
            $row = DB::selectOne("select * from portal.start_report(decode(?, 'hex'), ?, decode(?, 'base64'), ?, ?, ?, ?)", [$this->token($r), $d['category'], $this->sealed($d['description']),
                $d['latitude'] ?? null, $d['longitude'] ?? null, $d['accuracy_m'] ?? null, null]);

            return redirect('/portail/signalements/'.$row->r_id.'/preuves')->with('reference', $row->r_reference);
        });
    }

    public function evidenceForm(Request $r, string $id)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->page('preuves', ['id' => $id, 'reference' => session('reference'), 'uploaded' => session('uploaded', 0)]);
    }

    /** Dépôt des preuves : le type est contrôlé d'après le CONTENU du fichier, jamais d'après ce que déclare le téléphone. */
    public function uploadEvidence(Request $r, string $id)
    {
        $c = $this->citizen($r);
        if (! $c) {
            return redirect('/portail/connexion');
        }
        $r->validate(['files' => 'required|array|min:1|max:5', 'files.*' => 'file|max:51200'], ['files.required' => 'Choisissez au moins un fichier (photo, vidéo ou PDF).', 'files.*.max' => 'Chaque fichier doit faire 50 Mo au plus.']);
        $code = (DB::selectOne('select r_code from portal.public_establishments() where r_id = ?', [$c->r_est])->r_code ?? 'x');
        $ok = 0;
        foreach ($r->file('files') as $f) {
            try {
                $v = EvidenceValidator::validate((string) file_get_contents($f->getRealPath()), (string) $f->getClientMimeType(), $code);
            } catch (\InvalidArgumentException $e) {
                return back()->withErrors(['form' => $e->getMessage()]);
            }
            $this->storage->put($v['key'], (string) file_get_contents($f->getRealPath()));
            try {
                DB::selectOne("select portal.add_evidence(decode(?, 'hex'), ?, ?, decode(?, 'hex'), ?, ?, now(), null, null)", [$this->token($r), $id, $v['key'], $v['sha256'], $v['size'], $v['mime']]);
                $ok++;
            } catch (QueryException $e) {
                $this->storage->delete($v['key']);   // pas d'objet orphelin

                return $this->run(fn () => throw $e);
            }
        }

        return redirect('/portail/signalements/'.$id.'/preuves')->with('uploaded', $ok + (int) session('uploaded', 0))->with('reference', session('reference'));
    }

    public function submit(Request $r, string $id)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->run(function () use ($r, $id) {
            $ref = DB::selectOne("select portal.submit_report(decode(?, 'hex'), ?) as ref", [$this->token($r), $id])->ref;

            return redirect('/portail/signalements')->with('sent', $ref);
        });
    }

    // ----- Messagerie -----
    public function threads(Request $r)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->page('messages', ['threads' => DB::select("select * from portal.my_threads(decode(?, 'hex'))", [$this->token($r)])]);
    }

    public function thread(Request $r, string $id)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->run(fn () => $this->page('fil', ['id' => $id, 'messages' => array_map(fn ($m) => ['from' => $m->r_sender, 'text' => $this->intake->open($m->r_body)['text'], 'at' => $m->r_at],
            DB::select("select * from portal.thread_messages(decode(?, 'hex'), ?)", [$this->token($r), $id]))]));
    }

    public function reply(Request $r, string $id)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }
        $d = $r->validate(['text' => 'required|string|max:4000'], ['text.required' => 'Écrivez votre message.']);

        return $this->run(function () use ($r, $id, $d) {
            DB::selectOne("select portal.citizen_post(decode(?, 'hex'), ?, decode(?, 'base64'))", [$this->token($r), $id, $this->sealed($d['text'])]);

            return redirect('/portail/messages/'.$id);
        });
    }

    // ----- Avertissements et courriel -----
    public function warnings(Request $r)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->page('avertissements', ['warnings' => array_map(fn ($w) => (object) ['ref' => $w->r_reference, 'level' => $w->r_level, 'subject' => $this->intake->open($w->r_subject)['text'], 'body' => $this->intake->open($w->r_body)['text'],
            'deadline' => $w->r_deadline, 'status' => $w->r_status, 'at' => $w->r_issued_at], DB::select("select * from portal.my_warnings(decode(?, 'hex'))", [$this->token($r)]))]);
    }

    public function acknowledge(Request $r, string $ref)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }

        return $this->run(function () use ($r, $ref) {
            DB::selectOne("select portal.acknowledge_warning(decode(?, 'hex'), ?)", [$this->token($r), $ref]);

            return redirect('/portail/avertissements');
        });
    }

    public function emailForm(Request $r)
    {
        return $this->citizen($r) ? $this->page('courriel') : redirect('/portail/connexion');
    }

    public function saveEmail(Request $r)
    {
        if (! $this->citizen($r)) {
            return redirect('/portail/connexion');
        }
        if ($r->input('action') === 'remove') {
            DB::selectOne("select portal.set_email(decode(?, 'hex'), null, null, false)", [$this->token($r)]);

            return redirect('/portail/courriel')->with('done', 'Votre adresse a été supprimée. Vous ne recevrez plus de courriels.');
        }
        $d = $r->validate(['email' => 'required|email:rfc|max:200', 'consent' => 'accepted'], ['email.*' => 'Entrez une adresse électronique valide.', 'consent.accepted' => 'Cochez la case pour accepter de recevoir des courriels de la mairie.']);

        return $this->run(function () use ($r, $d) {
            DB::selectOne("select portal.set_email(decode(?, 'hex'), decode(?, 'base64'), decode(?, 'hex'), true)", [$this->token($r), base64_encode($this->intake->seal(['email' => strtolower($d['email'])])), hash('sha256', strtolower($d['email']))]);

            return redirect('/portail/courriel')->with('done', 'Adresse enregistrée. Vous pouvez la supprimer à tout moment.');
        });
    }
}
