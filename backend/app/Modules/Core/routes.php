<?php
use App\Modules\Civil\Http\BirthController as Birth;
use App\Modules\Documents\Http\DocumentController as Doc;
use App\Modules\Establishments\Http\EstablishmentController as Est;
use App\Modules\Iam\Http\AuthController;
use App\Modules\Iam\Http\DeviceController;
use App\Modules\Iam\Http\SetupController;
use App\Modules\Portal\Http\PredeclarationController as Pre;
use App\Modules\Portal\Http\UssdController;
use App\Modules\Sync\Http\SyncController as Sync;
use App\Modules\Territories\Http\TerritoryController;
use Illuminate\Support\Facades\Route;

Route::prefix('api/v1')->middleware('api')->group(function () {
    Route::get('setup/status', [SetupController::class, 'status']);
    Route::post('setup/first-run', [SetupController::class, 'firstRun'])->middleware('throttle:5,1');
    Route::post('auth/login', [AuthController::class, 'login'])->middleware('throttle:10,1');
    Route::get('documents/verify/{code}', [Doc::class, 'verify'])->where('code', '[A-Za-z0-9]{20}')->middleware('throttle:30,1');
    Route::post('channels/ussd/session', [UssdController::class, 'session'])->middleware('throttle:120,1');
    Route::post('auth/refresh', [AuthController::class, 'refresh'])->middleware('throttle:30,1');

    Route::middleware(['auth:civitas', 'ctx'])->group(function () {
        Route::post('auth/logout', [AuthController::class, 'logout']);
        Route::get('auth/me', [AuthController::class, 'me']);
        Route::post('auth/password', [AuthController::class, 'changePassword'])->name('auth.password');

        Route::get('territories/tree', [TerritoryController::class, 'tree']);
        Route::post('territories/import', [TerritoryController::class, 'import'])->middleware('perm:est.create');

        Route::get('establishments', [Est::class, 'index']);
        Route::get('establishments/{id}', [Est::class, 'show'])->whereUuid('id');
        Route::post('establishments', [Est::class, 'store'])->middleware('perm:est.create');
        Route::post('establishments/{id}/activate', [Est::class, 'activate'])->whereUuid('id')->middleware('perm:est.update');
        Route::post('establishments/{id}/suspend', [Est::class, 'suspend'])->whereUuid('id')->middleware('perm:est.suspend');
        Route::post('establishments/{id}/close', [Est::class, 'close'])->whereUuid('id')->middleware('perm:est.suspend');
        Route::post('establishments/{id}/admins', [Est::class, 'createAdmin'])->whereUuid('id')->middleware('perm:est.admins.manage');

        Route::get('civil/births', [Birth::class, 'index']);
        Route::post('civil/births', [Birth::class, 'store'])->middleware('perm:civil.births.create');
        Route::get('civil/births/{id}', [Birth::class, 'show'])->whereUuid('id');
        Route::patch('civil/births/{id}', [Birth::class, 'update'])->whereUuid('id');
        Route::get('civil/births/{id}/timeline', [Birth::class, 'timeline'])->whereUuid('id');
        Route::post('civil/births/{id}/content', [Birth::class, 'content'])->whereUuid('id');
        Route::post('civil/births/{id}/{action}', [Birth::class, 'transition'])->whereUuid('id')->whereIn('action', array_keys(Birth::ACTIONS));
        Route::post('civil/birth-acts/{id}/content', [Birth::class, 'actContent'])->whereUuid('id');
        Route::post('civil/rectifications', [Birth::class, 'requestRectification']);
        Route::post('civil/rectifications/{id}/decision', [Birth::class, 'decideRectification'])->whereUuid('id');

        Route::get('documents/types', [Doc::class, 'types']);
        Route::get('documents/requests', [Doc::class, 'index']);
        Route::post('documents/requests', [Doc::class, 'store'])->middleware('perm:documents.requests.create');
        Route::post('documents/requests/{id}/{action}', [Doc::class, 'transition'])->whereUuid('id')->whereIn('action', ['review', 'approve', 'reject', 'issue']);
        Route::post('documents/issued/{id}/sign', [Doc::class, 'sign'])->whereUuid('id');

        Route::post('sync/register-device', [Sync::class, 'registerDevice'])->middleware('perm:sync.devices.register');
        Route::post('devices/{id}/approve', [Sync::class, 'approveDevice'])->whereUuid('id')->middleware('perm:users.manage');
        Route::post('sync/push', [Sync::class, 'push'])->middleware(['perm:sync.operations.push', 'throttle:60,1']);
        Route::get('sync/pull', [Sync::class, 'pull'])->middleware('perm:sync.operations.push');
        Route::post('sync/checkpoint', [Sync::class, 'checkpoint'])->middleware('perm:sync.operations.push');
        Route::get('sync/status', [Sync::class, 'status']);
        Route::get('sync/conflicts', [Sync::class, 'conflicts'])->middleware('perm:sync.conflicts.resolve');
        Route::post('sync/conflicts/{id}/resolve', [Sync::class, 'resolveConflict'])->whereUuid('id');

        Route::get('portal/predeclarations', [Pre::class, 'index']);
        Route::post('portal/predeclarations/{id}/content', [Pre::class, 'content'])->whereUuid('id');
        Route::post('portal/predeclarations/{id}/convert', [Pre::class, 'convert'])->whereUuid('id');
        Route::post('portal/predeclarations/{id}/reject', [Pre::class, 'reject'])->whereUuid('id');
        Route::get('portal/accounts/lookup', [Pre::class, 'lookupAccount']);
        Route::post('portal/accounts/{id}/verify-identity', [Pre::class, 'verifyIdentity'])->whereUuid('id');
        Route::post('portal/notify', [Pre::class, 'notify']);

        Route::post('devices/{id}/revoke', [DeviceController::class, 'revoke'])->whereUuid('id')->middleware('perm:devices.revoke');
    });
});
