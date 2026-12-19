<?php

namespace App\Modules\Sync\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Civil\BirthSealer;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Sync\DeviceSignature;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Validator;

/**
 * Synchronisation Offline-First. Le serveur : (1) vérifie la signature Ed25519 de l'appareil, (2) chiffre le contenu (l'appareil n'a jamais les clés),
 * (3) laisse la base REVALIDER tout (droits, périmètre, états, versions, idempotence, anti-rejeu). Seuls brouillon et soumission sont rejouables (RG3).
 */
class SyncController extends Controller
{
    use MapsDatabaseErrors;

    public function __construct(private BirthSealer $sealer) {}

    private function raw($v): ?string
    {
        return $v === null ? null : (is_resource($v) ? stream_get_contents($v) : $v);
    }

    public function registerDevice(Request $r)
    {
        $d = $r->validate(['label' => 'required|string|max:100', 'platform' => 'required|in:android,ios,windows,linux', 'public_key' => 'required|string|max:100']);
        $pk = base64_decode($d['public_key'], true);
        if ($pk === false || strlen($pk) !== SODIUM_CRYPTO_SIGN_PUBLICKEYBYTES) {
            return response()->json(['code' => 'CLE_INVALIDE', 'message' => 'La clé de l\'appareil est invalide.'], 422);
        }

        return $this->guard(function () use ($r, $d) {
            $row = DB::selectOne("insert into iam.devices(user_id, establishment_id, label, platform, public_key) values (?, ?, ?, ?, decode(?, 'base64')) returning id",
                [$r->user()->id, $r->user()->establishment_id, $d['label'], $d['platform'], $d['public_key']]);
            AuditLogger::log($r, 'device.registered', 'device', $row->id);

            // L'appareil n'est utilisable qu'après approbation par un administrateur (jamais par lui-même : imposé par la base).
            return response()->json(['data' => ['device_id' => $row->id, 'status' => 'EN_ATTENTE_APPROBATION']], 201);
        });
    }

    public function approveDevice(Request $r, string $id)
    {
        return $this->guard(function () use ($r, $id) {
            $row = DB::selectOne('update iam.devices set approved_at = now() where id = ? and approved_at is null returning id', [$id]);
            if (! $row) {
                return $this->notFound();
            }
            AuditLogger::log($r, 'device.approved', 'device', $id);

            return response()->noContent();
        });
    }

    public function push(Request $r)
    {
        $d = $r->validate(['device_id' => 'required|uuid', 'operations' => 'required|array|min:1|max:200',
            'operations.*.op_id' => 'required|uuid', 'operations.*.idempotency_key' => 'required|string|min:8|max:100', 'operations.*.nonce' => 'required|string|min:8|max:100',
            'operations.*.client_ts' => ['required', 'date_format:Y-m-d\TH:i:s\Z'], 'operations.*.action' => 'required|string|max:30',
            'operations.*.entity_id' => 'nullable|uuid', 'operations.*.base_version' => 'nullable|integer|min:1', 'operations.*.payload' => 'present|array',
            'operations.*.signature' => 'required|string|max:200']);
        $dev = DB::selectOne('select id, establishment_id, public_key from iam.devices where id = ? and user_id = ?', [$d['device_id'], $r->user()->id]);
        if (! $dev) {
            return $this->notFound();
        }
        $pub = (string) $this->raw($dev->public_key);

        $acks = [];
        foreach ($d['operations'] as $op) {
            $op['device_id'] = $d['device_id'];
            $sig = base64_decode($op['signature'], true);
            if ($sig === false || ! DeviceSignature::verify($pub, DeviceSignature::canonical($op), $sig)) {   // authenticité de l'auteur et de l'appareil (S-08)
                AuditLogger::log($r, 'sync.bad_signature', 'device', $d['device_id'], null, ['op_id' => $op['op_id']]);
                $acks[] = ['op_id' => $op['op_id'], 'status' => 'REJECTED', 'detail' => 'Signature de l\'opération invalide', 'server_version' => null];

                continue;
            }
            $payload = $this->serverPayload($op, $dev->establishment_id);
            if (is_string($payload)) {
                $acks[] = ['op_id' => $op['op_id'], 'status' => 'REJECTED', 'detail' => $payload, 'server_version' => null];

                continue;
            }
            $row = DB::selectOne("select * from sync.apply_operation(?, ?, ?, ?, ?::timestamptz, ?, ?, ?, ?::jsonb, decode(?, 'base64'))", [
                $op['op_id'], $d['device_id'], $op['idempotency_key'], $op['nonce'], $op['client_ts'], $op['action'], $op['entity_id'] ?? null,
                $op['base_version'] ?? null, json_encode($payload, JSON_UNESCAPED_UNICODE), $op['signature']]);
            $acks[] = ['op_id' => $op['op_id'], 'status' => $row->r_status, 'detail' => $row->r_detail, 'server_version' => $row->r_version];
        }
        DB::update('update iam.devices set last_seen_at = now() where id = ?', [$d['device_id']]);

        return ['data' => $acks];   // 200 même si certaines opérations sont refusées : chaque accusé porte son statut
    }

    /** @return array|string charge utile pour la base, ou message de rejet */
    private function serverPayload(array $op, string $est): array|string
    {
        if (! in_array($op['action'], ['CREATE_DRAFT', 'UPDATE_DRAFT'], true)) {
            return ['client_payload_sha256' => DeviceSignature::payloadSha256($op['payload'])];
        }
        $v = Validator::make($op['payload'], ['channel' => 'required|in:MOBILE,RELAY_AGENT,KIOSK,COUNTER', 'zone_level' => 'required|integer|between:1,4',
            'birth_date' => 'required|date_format:Y-m-d', 'declared_on' => 'nullable|date_format:Y-m-d', 'content' => 'required|array'] + BirthSealer::contentRules('content.'));
        if ($v->fails()) {
            return 'Données de l\'opération invalides';
        }
        [$blob, $sha, $dup] = $this->sealer->seal($est, $this->sealer->payload($op['payload']['content']), $op['payload']['birth_date']);

        return ['channel' => $op['payload']['channel'], 'zone_level' => $op['payload']['zone_level'], 'birth_date' => $op['payload']['birth_date'],
            'declared_on' => $op['payload']['declared_on'] ?? null, 'content_b64' => $blob, 'content_sha256' => $sha, 'dup_hash' => $dup,
            'client_payload_sha256' => DeviceSignature::payloadSha256($op['payload'])];   // le texte clair n'est jamais conservé dans le journal
    }

    /** Tirage : changements des dossiers de l'utilisateur ; contenu fourni pour les dossiers encore modifiables (consultation journalisée par la base). */
    public function pull(Request $r)
    {
        $d = $r->validate(['device_id' => 'required|uuid', 'since' => 'required|integer|min:0', 'limit' => 'sometimes|integer|between:1,200']);
        $dev = DB::selectOne('select establishment_id from iam.devices where id = ? and user_id = ?', [$d['device_id'], $r->user()->id]);
        if (! $dev) {
            return $this->notFound();
        }
        $out = [];
        $last = (int) $d['since'];
        foreach (DB::select('select * from sync.pull(?, ?)', [$d['since'], $d['limit'] ?? 100]) as $c) {
            $item = ['seq' => $c->seq, 'entity_id' => $c->entity_id, 'version' => $c->version, 'status' => $c->status];
            if (in_array($c->status, ['DRAFT', 'INCOMPLETE'], true)) {
                $item['content'] = $this->sealer->open($dev->establishment_id, DB::selectOne('select civil.read_birth_content(?, ?) as c', [$c->entity_id, 'saisie_dossier'])->c);
                $m = DB::selectOne('select reference, birth_date, late from civil.birth_declarations where id = ?', [$c->entity_id]);
                $item += ['reference' => $m->reference, 'birth_date' => $m->birth_date, 'late' => $m->late];
            }
            $out[] = $item;
            $last = max($last, $c->seq);
        }

        return ['data' => $out, 'next_since' => $last];
    }

    public function checkpoint(Request $r)
    {
        $d = $r->validate(['device_id' => 'required|uuid', 'seq' => 'required|integer|min:0']);

        return $this->guard(fn () => ['data' => ['last_seq' => DB::selectOne('select sync.save_checkpoint(?, ?) as s', [$d['device_id'], $d['seq']])->s]]);
    }

    public function conflicts()
    {
        return ['data' => DB::select("select id, entity_id, base_version, server_version, created_at from sync.conflicts where status = 'OPEN' order by created_at limit 100")];
    }

    public function resolveConflict(Request $r, string $id)
    {
        $d = $r->validate(['resolution' => 'required|string|max:30', 'note' => 'nullable|string|max:500']);

        return $this->guard(function () use ($id, $d) {
            DB::selectOne('select sync.resolve_conflict(?, ?, ?)', [$id, $d['resolution'], $d['note'] ?? null]);

            return response()->noContent();
        });
    }

    public function status(Request $r)
    {
        return ['data' => ['open_conflicts' => DB::selectOne("select count(*) c from sync.conflicts where status = 'OPEN'")->c,
            'quarantined' => DB::selectOne("select count(*) c from sync.operations where status = 'QUARANTINED'")->c]];
    }
}
