<?php

namespace App\Modules\Core;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\Http\Middleware\ApiHeaders;
use App\Modules\Core\Http\Middleware\RequirePermission;
use App\Modules\Core\Http\Middleware\SetDatabaseContext;
use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Crypto\Kms;
use App\Modules\Crypto\SimulatedKms;
use App\Modules\Mail\EmailGateway;
use App\Modules\Mail\SimulatedEmail;
use App\Modules\Payment\PaymentGateway;
use App\Modules\Payment\SimulatedPayment;
use App\Modules\Signature\SignatureProvider;
use App\Modules\Signature\SimulatedSignature;
use App\Modules\Sms\SimulatedSms;
use App\Modules\Sms\SmsGateway;
use App\Modules\Storage\EvidenceScanner;
use App\Modules\Storage\LocalDiskStorage;
use App\Modules\Storage\ObjectStorage;
use App\Modules\Storage\SimulatedScanner;
use Illuminate\Auth\GenericUser;
use Illuminate\Cache\RateLimiting\Limit;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\RateLimiter;
use Illuminate\Support\Facades\Route;
use Illuminate\Support\ServiceProvider;

class CoreServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        // ⚠ Simulateur de KMS : refusé en production (cahier 18.2 : KMS/HSM national à raccorder).
        $this->app->singleton(Kms::class, fn () => new SimulatedKms((string) config('civitas.kms_sim_key'), app()->environment('production')));
        // ⚠ Signature SIMULÉE (sans valeur juridique) : refusée en production.
        $this->app->singleton(SignatureProvider::class, fn () => new SimulatedSignature((string) config('civitas.signature_sim_key'), app()->environment('production')));
        $this->app->singleton(IntakeCrypto::class, fn ($a) => new IntakeCrypto($a->make(Kms::class), (string) config('civitas.portal_intake_dek')));
        // ⚠ Passerelle SMS simulée : aucun SMS réel ; refusée en production (opérateur à raccorder).
        $this->app->singleton(SmsGateway::class, fn () => new SimulatedSms(storage_path('logs/sms-simulator.log'), app()->environment('production')));
        // ⚠ Tous ces adapters sont des SIMULATEURS / dev : chacun REFUSE de démarrer en production (prestataires réels à raccorder, cahier 18.2).
        $this->app->singleton(PaymentGateway::class, fn () => new SimulatedPayment(app()->environment('production')));
        $this->app->singleton(ObjectStorage::class, fn () => new LocalDiskStorage(storage_path('app/evidence'), app()->environment('production')));
        $this->app->singleton(EvidenceScanner::class, fn () => new SimulatedScanner(app()->environment('production')));
        $this->app->singleton(EmailGateway::class, fn () => new SimulatedEmail(storage_path('logs/email-simulator.log'), app()->environment('production')));
        $pg = config('database.connections.pgsql');
        // Connexion « migrator » : compte distinct, réservé aux migrations.
        config(['database.connections.migrator' => array_merge($pg, [
            'username' => config('civitas.migration_username'), 'password' => config('civitas.migration_password')])]);
        // Connexion « audit » : transactions courtes et séparées, pour ne pas tenir le verrou de la chaîne pendant une requête.
        config(['database.connections.audit' => $pg]);
        config(['auth.guards.civitas' => ['driver' => 'civitas-token']]);
        // Argon2id IMPOSÉ (cahier 10.2), quel que soit le squelette ; la base refuse de toute façon un autre algorithme (CHECK).
        config(['hashing.driver' => 'argon2id', 'hashing.argon' => ['memory' => 65536, 'time' => 4, 'threads' => 1]]);
    }

    public function boot(): void
    {
        if (app()->environment('production') && config('civitas.demo_mode')) {
            throw new \RuntimeException('DEMO_MODE doit être désactivé en production (S-24).');
        }

        // Authentification par jeton opaque : le jeton n'est jamais stocké, seule son empreinte SHA-256 l'est.
        // La résolution passe par une fonction SQL d'avant-authentification (la RLS échoue fermé sans contexte).
        Auth::viaRequest('civitas-token', function (Request $r) {
            $token = $r->bearerToken();
            if (! $token || strlen($token) > 256) {
                return null;
            }
            $row = DB::selectOne("select * from iam.authenticate_token(decode(?, 'hex'))", [hash('sha256', $token)]);
            if (! $row) {
                return null;
            }

            return new GenericUser([
                'id' => $row->r_user_id, 'establishment_id' => $row->r_establishment_id,
                'establishment_path' => $row->r_establishment_path, 'must_change_password' => $row->r_must_change_password,
                'device_id' => $row->r_device_id, 'family_id' => $row->r_family_id,
            ]);
        });

        $this->app->terminating(fn () => AuditLogger::flush());   // routes sans transaction (connexion, retours du prestataire…)
        Route::aliasMiddleware('ctx', SetDatabaseContext::class);
        Route::aliasMiddleware('perm', RequirePermission::class);
        Route::aliasMiddleware('api.headers', ApiHeaders::class);
        // Limitation de débit par IP, par compte et par route (cahier 10.8, S-18). Les limiteurs numériques (throttle:N,M) restent par IP + route.
        RateLimiter::for('api', fn (Request $r) => [Limit::perMinute(240)->by(RateLimitKeys::api(($u = $r->user()) ? (string) $u->getAuthIdentifier() : null, (string) $r->ip())), Limit::perMinute(900)->by(RateLimitKeys::apiIp((string) $r->ip()))]);
        RateLimiter::for('login', fn (Request $r) => [Limit::perMinute(5)->by(RateLimitKeys::login((string) $r->ip(), (string) $r->input('email'))), Limit::perMinute(30)->by(RateLimitKeys::loginIp((string) $r->ip()))]);
        $this->loadRoutesFrom(__DIR__.'/routes.php');
        $this->loadRoutesFrom(__DIR__.'/../Portal/routes.php');
    }
}
