<?php

namespace App\Modules\Iam\Http;

use App\Modules\Audit\AuditLogger;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

class DeviceController extends Controller
{
    public function revoke(Request $r, string $id)
    {
        $d = $r->validate(['reason' => 'required|string|max:200']);
        $ok = DB::selectOne('select iam.revoke_device(?, ?, ?) as ok', [$id, $r->user()->id, $d['reason']])->ok;
        if (! $ok) {
            return response()->json(['code' => 'INTROUVABLE', 'message' => 'Élément introuvable.'], 404);
        }
        AuditLogger::log($r, 'device.revoked', 'device', $id, null, ['reason' => $d['reason']]);

        return response()->noContent();
    }
}
