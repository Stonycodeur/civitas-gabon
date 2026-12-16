<?php

use App\Modules\Access\Http\AccessController as Access;
use App\Modules\Archives\Http\ArchiveController as Arch;
use App\Modules\Citizens\Http\CitizenController as Citizen;
use App\Modules\Civil\Http\BirthController as Birth;
use App\Modules\Civil\Http\EventController as Ev;
use App\Modules\Documents\Http\DocumentController as Doc;
use App\Modules\Establishments\Http\EstablishmentController as Est;
use App\Modules\Finance\Http\FinanceController as Fin;
use App\Modules\Finance\Http\StatsController as Stats;
use App\Modules\Iam\Http\AuthController;
use App\Modules\Iam\Http\DeviceController;
use App\Modules\Iam\Http\SetupController;
use App\Modules\Municipal\Http\MunicipalController as Mun;
use App\Modules\Portal\Http\PredeclarationController as Pre;
use App\Modules\Portal\Http\UssdController;
use App\Modules\Reports\Http\CommsController as Comms;
use App\Modules\Reports\Http\ReportController as Rep;
use App\Modules\Sync\Http\SyncController as Sync;
use App\Modules\Territories\Http\TerritoryController;
use Illuminate\Support\Facades\Route;

Route::prefix('api/v1')->middleware(['api', 'api.headers'])->group(function () {
    Route::get('setup/status', [SetupController::class, 'status']);
    Route::post('setup/first-run', [SetupController::class, 'firstRun'])->middleware('throttle:5,1');
    Route::post('auth/login', [AuthController::class, 'login'])->middleware('throttle:login');
    Route::get('documents/verify/{code}', [Doc::class, 'verify'])->where('code', '[A-Za-z0-9]{20}')->middleware('throttle:30,1');
    Route::post('channels/ussd/session', [UssdController::class, 'session'])->middleware('throttle:120,1');
    Route::post('payments/webhook', [Fin::class, 'webhook'])->middleware('throttle:300,1');
    Route::get('receipts/verify/{code}', [Fin::class, 'verifyReceipt'])->where('code', '[A-Za-z0-9]{20}')->middleware('throttle:30,1');
    Route::post('auth/refresh', [AuthController::class, 'refresh'])->middleware('throttle:30,1');

    Route::middleware(['auth:civitas', 'throttle:api', 'ctx'])->group(function () {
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

        Route::post('users', [Access::class, 'createUser'])->middleware('perm:users.manage');
        Route::post('users/{id}/roles', [Access::class, 'assignRole'])->whereUuid('id')->middleware('perm:roles.manage');
        Route::put('users/{id}/permissions', [Access::class, 'grantPermission'])->whereUuid('id')->middleware('perm:permissions.grant');
        Route::post('users/{id}/habilitations', [Access::class, 'createHabilitation'])->whereUuid('id')->middleware('perm:permissions.grant');
        Route::delete('users/{id}/habilitations/{hid}', [Access::class, 'revokeHabilitation'])->whereUuid('id')->whereUuid('hid')->middleware('perm:permissions.grant');

        Route::post('civil/event-rectifications', [Ev::class, 'requestRectification']);
        Route::post('civil/event-rectifications/{id}/decision', [Ev::class, 'decideRectification'])->whereUuid('id');
        Route::post('civil/mentions', [Ev::class, 'addMention']);
        Route::get('civil/{segment}', [Ev::class, 'index'])->whereIn('segment', array_keys(Ev::KINDS));
        Route::post('civil/{segment}', [Ev::class, 'store'])->whereIn('segment', array_keys(Ev::KINDS));
        Route::get('civil/{segment}/{id}/timeline', [Ev::class, 'timeline'])->whereIn('segment', array_keys(Ev::KINDS))->whereUuid('id');
        Route::post('civil/{segment}/{id}/content', [Ev::class, 'content'])->whereIn('segment', array_keys(Ev::KINDS))->whereUuid('id');
        Route::post('civil/{segment}/{id}/{action}', [Ev::class, 'transition'])->whereIn('segment', array_keys(Ev::KINDS))->whereUuid('id')->whereIn('action', ['submit', 'review', 'request_info', 'approve', 'reject', 'register', 'cancel']);

        Route::post('citizens', [Citizen::class, 'store']);
        Route::post('citizens/search', [Citizen::class, 'search']);
        Route::post('citizens/{id}/content', [Citizen::class, 'content'])->whereUuid('id');

        Route::get('archives', [Arch::class, 'index']);
        Route::post('archives', [Arch::class, 'store']);
        Route::post('archives/{id}/av-result', [Arch::class, 'avResult'])->whereUuid('id');
        Route::post('archives/{id}/download', [Arch::class, 'download'])->whereUuid('id');
        Route::post('archives/{id}/eliminate', [Arch::class, 'eliminate'])->whereUuid('id');
        Route::post('archives/{id}/suggestions', [Arch::class, 'addSuggestion'])->whereUuid('id');
        Route::post('archives/suggestions/{id}/review', [Arch::class, 'reviewSuggestion'])->whereUuid('id');

        Route::get('mun/complaints', [Mun::class, 'complaints']);
        Route::get('mun/complaints/overdue', [Mun::class, 'overdue']);
        Route::post('mun/complaints', [Mun::class, 'storeComplaint']);
        Route::get('mun/complaints/{id}/history', [Mun::class, 'complaintHistory'])->whereUuid('id');
        Route::post('mun/complaints/{id}/{action}', [Mun::class, 'complaintAction'])->whereUuid('id')->whereIn('action', ['assign', 'start', 'resolve', 'close', 'reject']);
        Route::get('mun/mail', [Mun::class, 'mail']);
        Route::post('mun/mail', [Mun::class, 'storeMail']);
        Route::post('mun/mail/{id}/{action}', [Mun::class, 'mailAction'])->whereUuid('id')->whereIn('action', ['route', 'answer', 'archive']);

        Route::post('finance/registers', [Fin::class, 'openRegister']);
        Route::post('finance/registers/{id}/close', [Fin::class, 'closeRegister'])->whereUuid('id');
        Route::post('finance/cash', [Fin::class, 'collectCash']);
        Route::post('finance/payments', [Fin::class, 'initiate']);
        Route::get('finance/receipts/{id}', [Fin::class, 'receipt'])->whereUuid('id');
        Route::get('finance/trial-balance', [Fin::class, 'trialBalance']);
        Route::post('finance/periods/close', [Fin::class, 'closePeriod']);
        Route::post('finance/periods/{id}/remit', [Fin::class, 'remit'])->whereUuid('id');
        Route::post('finance/entries/{id}/reverse', [Fin::class, 'reverse'])->whereUuid('id');
        Route::get('stats/births', [Stats::class, 'births']);
        Route::get('stats/supervision', [Stats::class, 'supervision']);

        Route::get('reports', [Rep::class, 'index']);
        Route::get('reports/nearby', [Rep::class, 'nearby']);
        Route::get('reports/{id}', [Rep::class, 'show'])->whereUuid('id');
        Route::post('reports/{id}/read', [Rep::class, 'read'])->whereUuid('id');
        Route::post('reports/{id}/reveal', [Rep::class, 'reveal'])->whereUuid('id');
        Route::post('reports/evidence/{id}/download', [Rep::class, 'evidence'])->whereUuid('id');
        Route::post('reports/{id}/threads', [Comms::class, 'openReportThread'])->whereUuid('id');
        Route::post('reports/{id}/email', [Comms::class, 'emailReporter'])->whereUuid('id');
        Route::post('reports/{id}/{action}', [Rep::class, 'transition'])->whereUuid('id')->whereIn('action', ['acknowledge', 'request_info', 'assign', 'start', 'resolve', 'close', 'reject']);
        Route::post('threads', [Comms::class, 'openThread']);
        Route::post('threads/{id}/messages', [Comms::class, 'post'])->whereUuid('id');
        Route::post('threads/{id}/read', [Comms::class, 'messages'])->whereUuid('id');
        Route::post('threads/{id}/close', [Comms::class, 'close'])->whereUuid('id');
        Route::post('warnings', [Comms::class, 'draftWarning']);
        Route::post('warnings/{id}/submit', [Comms::class, 'submitWarning'])->whereUuid('id');
        Route::post('warnings/{id}/issue', [Comms::class, 'issueWarning'])->whereUuid('id');
        Route::post('warnings/{id}/withdraw', [Comms::class, 'withdrawWarning'])->whereUuid('id');

        Route::post('devices/{id}/revoke', [DeviceController::class, 'revoke'])->whereUuid('id')->middleware('perm:devices.revoke');
    });
});
