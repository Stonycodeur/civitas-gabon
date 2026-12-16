<?php

namespace App\Modules\Portal\Http;

use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Portal\OtpService;
use App\Modules\Portal\Phone;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/**
 * Portail citoyen : pages rendues côté serveur (Blade), sans JavaScript indispensable, une question par écran, langage simple.
 * ⚠ Non exécuté ni rendu dans l'environnement de génération (pas de Laravel) : à valider en recette (parcours, WCAG 2.2 AA, 2G/3G).
 */
class PortalController extends Controller
{
    private const WORDS = ['RECU' => 'Reçu', 'EN_COURS' => 'En cours de traitement', 'COMPLEMENT_DEMANDE' => 'Un complément d\'information est demandé', 'VALIDE' => 'Validé',
        'ACTE_ENREGISTRE' => 'Acte enregistré', 'REFUSE' => 'Refusé', 'ANNULE' => 'Annulé', 'EXPIRE' => 'Expiré', 'INCONNU' => 'Numéro inconnu'];

    private const LETTERS = ['required', 'string', 'max:100', "regex:/^[\\pL][\\pL' -]{1,99}$/u"];

    // clé de session => [question, type]. Une seule question par écran.
    private const STEPS = [
        'enfant-nom' => ['child.last_name', 'Quel est le nom de famille de l\'enfant ?', 'text'],
        'enfant-prenom' => ['child.first_name', 'Quel est le prénom de l\'enfant ?', 'text'],
        'enfant-sexe' => ['child.sex', 'L\'enfant est…', 'F=Une fille|M=Un garçon'],
        'naissance-date' => ['birth_date', 'Quelle est la date de naissance ?', 'date'],
        'naissance-lieu' => ['child.birth_place', 'Où l\'enfant est-il né ? (maternité, quartier, village)', 'place'],
        'mere-nom' => ['mother.last_name', 'Quel est le nom de famille de la mère ?', 'text'],
        'mere-prenom' => ['mother.first_name', 'Quel est le prénom de la mère ?', 'text'],
        'lien' => ['declarant.relation', 'Quel est votre lien avec l\'enfant ?', 'mère=Je suis la mère|père=Je suis le père|autre=Un autre proche'],
    ];

    public function __construct(private OtpService $otp, private IntakeCrypto $intake) {}

    private function page(string $v, array $d = [])
    {
        return view("portail.$v", $d + ['kiosk' => (bool) config('civitas.kiosk')]);
    }

    private function citizen(Request $r): ?object
    {
        $t = $r->cookie('civitas_portal');
        if (! is_string($t) || strlen($t) !== 64) {
            return null;
        }

        return DB::selectOne("select * from portal.authenticate(decode(?, 'hex'))", [hash('sha256', $t)]) ?: null;
    }

    private function login(string $account)
    {
        $token = bin2hex(random_bytes(32));
        DB::selectOne("select portal.start_session(?, decode(?, 'hex'))", [$account, hash('sha256', $token)]);

        return cookie('civitas_portal', $token, 0, '/portail', null, true, true, false, 'Lax');   // cookie de session, HttpOnly, Secure
    }

    public function home()
    {
        return $this->page('home');
    }

    // ----- Niveau 0 : vérifier un document, suivre un dossier (sans compte) -----
    public function verifyForm()
    {
        return $this->page('verify', ['result' => null]);
    }

    public function verify(Request $r)
    {
        $d = $r->validate(['code' => ['required', 'regex:/^[A-Za-z0-9 ]{20,24}$/']], ['code.*' => 'Le code doit comporter 20 caractères (lettres A à F et chiffres).']);
        $v = DB::selectOne('select * from doc.verify(?)', [str_replace(' ', '', $d['code'])]);

        return $this->page('verify', ['result' => $v]);
    }

    public function trackForm()
    {
        return $this->page('track', ['result' => null, 'words' => self::WORDS]);
    }

    public function track(Request $r)
    {
        $d = $r->validate(['reference' => ['required', 'regex:/^[A-Za-z0-9-]{5,40}$/']], ['reference.*' => 'Recopiez le numéro de dossier reçu par SMS ou sur votre reçu.']);

        return $this->page('track', ['result' => DB::selectOne('select * from portal.track(?)', [$d['reference']]), 'words' => self::WORDS, 'reference' => $d['reference']]);
    }

    // ----- Niveau 1 : numéro de téléphone + code reçu par SMS -----
    public function loginForm()
    {
        return $this->page('login');
    }

    public function sendCode(Request $r)
    {
        $d = $r->validate(['phone' => 'required|string|max:25'], ['phone.required' => 'Entrez votre numéro de téléphone.']);
        $phone = Phone::normalize($d['phone']);
        if (! $phone) {
            return back()->withErrors(['phone' => 'Ce numéro ne semble pas correct. Exemple : 06 12 34 56 78'])->withInput();
        }
        $st = $this->otp->request($phone);
        if ($st !== 'OK') {
            return back()->withErrors(['phone' => 'Trop de demandes. Réessayez plus tard ou présentez-vous à la mairie.']);
        }
        $r->session()->put('portal_phone', $phone);

        return redirect('/portail/connexion/code');   // même réponse que le numéro soit connu ou non : pas d'énumération
    }

    public function codeForm(Request $r)
    {
        return $r->session()->has('portal_phone') ? $this->page('code') : redirect('/portail/connexion');
    }

    public function checkCode(Request $r)
    {
        $phone = $r->session()->get('portal_phone');
        if (! $phone) {
            return redirect('/portail/connexion');
        }
        $d = $r->validate(['code' => 'required|string|max:12'], ['code.required' => 'Entrez le code reçu par SMS.']);
        $res = $this->otp->verify($phone, $d['code']);
        if ($res['status'] === 'OK') {
            if ($res['account']) {
                return redirect('/portail/declarer')->withCookie($this->login($res['account']));
            }
            $r->session()->put('portal_verified', true);

            return redirect('/portail/inscription');
        }
        $msg = ['INVALIDE' => 'Ce code est incorrect.', 'EXPIRE' => 'Ce code a expiré. Demandez-en un nouveau.', 'BLOQUE' => 'Ce compte est bloqué. Présentez-vous à la mairie.'][$res['status']] ?? 'Demandez un nouveau code.';

        return back()->withErrors(['code' => $msg]);
    }

    public function registerForm(Request $r)
    {
        if (! $r->session()->get('portal_verified')) {
            return redirect('/portail/connexion');
        }

        return $this->page('register', ['territories' => array_values(array_filter(DB::select('select * from portal.public_territories()'), fn ($t) => in_array($t->r_level, ['COMMUNE', 'ARRONDISSEMENT', 'QUARTIER_VILLAGE'], true)))]);
    }

    public function register(Request $r)
    {
        $phone = $r->session()->get('portal_phone');
        if (! $phone || ! $r->session()->get('portal_verified')) {
            return redirect('/portail/connexion');
        }
        $d = $r->validate(['territory' => 'required|uuid'], ['territory.*' => 'Choisissez l\'endroit où vous habitez.']);
        try {
            $acc = DB::selectOne("select portal.create_account(decode(?, 'hex'), decode(?, 'base64'), ?) as id", [$this->otp->phoneHash($phone), base64_encode($this->intake->seal(['phone' => $phone])), $d['territory']])->id;
        } catch (QueryException $e) {
            if (in_array($e->errorInfo[0] ?? '', ['CV001', 'CV002', 'CV005'], true)) {
                return back()->withErrors(['territory' => 'Aucun service n\'est encore ouvert pour votre territoire. Présentez-vous à la mairie.']);
            }
            throw $e;
        }
        $r->session()->forget('portal_verified');

        return redirect('/portail/declarer')->withCookie($this->login($acc));
    }

    // ----- Déclaration de naissance : une question par écran, reprise là où l'on s'est arrêté -----
    public function step(Request $r, ?string $step = null)
    {
        $c = $this->citizen($r);
        if (! $c) {
            return redirect('/portail/connexion');
        }
        $keys = array_keys(self::STEPS);
        $step ??= $keys[0];
        if ($step === 'verifier') {
            return $this->page('review', ['answers' => $this->answers($r), 'labels' => array_map(fn ($s) => $s[1], self::STEPS), 'error' => session('submit_error')]);
        }
        if (! isset(self::STEPS[$step])) {
            return redirect('/portail/declarer');
        }
        $i = array_search($step, $keys, true);
        [$field, $q, $type] = self::STEPS[$step];

        return $this->page('step', ['step' => $step, 'question' => $q, 'type' => $type, 'value' => $this->answers($r)[$step] ?? '', 'n' => $i + 1, 'total' => count($keys), 'prev' => $i > 0 ? $keys[$i - 1] : null]);
    }

    private function answers(Request $r): array
    {
        return (array) $r->session()->get('decl', []);
    }

    public function saveStep(Request $r, string $step)
    {
        if (! $this->citizen($r) || ! isset(self::STEPS[$step])) {
            return redirect('/portail/connexion');
        }
        $type = self::STEPS[$step][2];
        $rule = match (true) {
            $type === 'text' => self::LETTERS,
            $type === 'date' => ['required', 'date_format:Y-m-d', 'before_or_equal:today', 'after_or_equal:'.date('Y-m-d', strtotime('-365 days'))],
            $type === 'place' => ['required', 'string', 'max:200'],
            default => ['required', 'in:'.implode(',', array_map(fn ($o) => explode('=', $o)[0], explode('|', $type)))],
        };
        $v = $r->validate(['answer' => $rule], ['answer.required' => 'Ce champ est obligatoire.', 'answer.regex' => 'Écrivez seulement des lettres.', 'answer.after_or_equal' => 'Cette naissance doit être déclarée directement à la mairie.',
            'answer.before_or_equal' => 'La date ne peut pas être dans le futur.', 'answer.date_format' => 'Indiquez une date valide.']);
        $a = $this->answers($r);
        $a[$step] = trim($v['answer']);
        $r->session()->put('decl', $a);   // sauvegarde automatique
        $keys = array_keys(self::STEPS);
        $i = array_search($step, $keys, true);

        return redirect('/portail/declarer/'.($keys[$i + 1] ?? 'verifier'));
    }

    public function submit(Request $r)
    {
        $c = $this->citizen($r);
        $phone = $r->session()->get('portal_phone');
        $a = $this->answers($r);
        if (! $c || ! $phone) {
            return redirect('/portail/connexion');
        }
        foreach (array_keys(self::STEPS) as $k) {
            if (empty($a[$k])) {
                return redirect('/portail/declarer/'.$k);
            }
        }
        if (! DB::selectOne('select portal.can(?, ?) as ok', [$c->r_account, 'declare_birth'])->ok) {
            return redirect('/portail/connexion');
        }
        $content = ['child' => ['last_name' => strtoupper($a['enfant-nom']), 'first_name' => $a['enfant-prenom'], 'sex' => $a['enfant-sexe'], 'birth_place' => $a['naissance-lieu']],
            'mother' => ['last_name' => strtoupper($a['mere-nom']), 'first_name' => $a['mere-prenom']], 'declarant' => ['relation' => $a['lien']]];
        try {
            $row = DB::selectOne("select * from portal.submit_predeclaration(decode(?, 'hex'), ?, 'WEB', ?::date, decode(?, 'base64'), decode(?, 'base64'))", [
                $this->otp->phoneHash($phone), $c->r_est, $a['naissance-date'], base64_encode($this->intake->seal($content)), base64_encode($this->intake->seal(['phone' => $phone]))]);
        } catch (QueryException $e) {
            $s = $e->errorInfo[0] ?? '';
            if (! in_array($s, ['CV001', 'CV006'], true)) {
                throw $e;
            }

            return redirect('/portail/declarer/verifier')->with('submit_error', $s === 'CV006' ? 'Vous avez déjà envoyé plusieurs déclarations aujourd\'hui. Présentez-vous à la mairie.' : 'Cette déclaration doit être faite directement à la mairie.');
        }
        $r->session()->forget('decl');

        return redirect('/portail/termine')->with('reference', $row->r_reference);
    }

    public function done(Request $r)
    {
        return $this->citizen($r) ? $this->page('done', ['reference' => session('reference')]) : redirect('/portail/connexion');
    }

    /** Déconnexion, et fin de session des bornes : rien n'est conservé (cahier 9.3). */
    public function logout(Request $r)
    {
        $t = $r->cookie('civitas_portal');
        if (is_string($t) && strlen($t) === 64) {
            DB::selectOne("select portal.end_session(decode(?, 'hex'))", [hash('sha256', $t)]);
        }
        $r->session()->flush();

        return redirect('/portail')->withCookie(cookie()->forget('civitas_portal', '/portail'));
    }
}
