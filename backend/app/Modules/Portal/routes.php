<?php

use App\Modules\Portal\Http\PortalController as P;
use App\Modules\Portal\Http\PortalHeaders;
use App\Modules\Reports\Http\CitizenReportController as CR;
use Illuminate\Support\Facades\Route;

Route::prefix('portail')->middleware(['web', PortalHeaders::class])->group(function () {
    Route::get('/', [P::class, 'home']);
    Route::get('verifier', [P::class, 'verifyForm']);
    Route::post('verifier', [P::class, 'verify'])->middleware('throttle:20,1');
    Route::get('suivi', [P::class, 'trackForm']);
    Route::post('suivi', [P::class, 'track'])->middleware('throttle:20,1');
    Route::get('connexion', [P::class, 'loginForm']);
    Route::post('connexion', [P::class, 'sendCode'])->middleware('throttle:5,1');
    Route::get('connexion/code', [P::class, 'codeForm']);
    Route::post('connexion/code', [P::class, 'checkCode'])->middleware('throttle:10,1');
    Route::get('inscription', [P::class, 'registerForm']);
    Route::post('inscription', [P::class, 'register'])->middleware('throttle:10,1');
    Route::get('declarer/{step?}', [P::class, 'step'])->where('step', '[a-z_]{1,30}');
    Route::post('declarer/{step}', [P::class, 'saveStep'])->where('step', '[a-z_]{1,30}');
    Route::post('soumettre', [P::class, 'submit'])->middleware('throttle:5,1');
    Route::get('termine', [P::class, 'done']);
    Route::match(['get', 'post'], 'fin', [P::class, 'logout']);
    Route::get('signalements', [CR::class, 'index']);
    Route::get('signalements/nouveau', [CR::class, 'create']);
    Route::post('signalements', [CR::class, 'store'])->middleware('throttle:10,1');
    Route::get('signalements/{id}/preuves', [CR::class, 'evidenceForm'])->whereUuid('id');
    Route::post('signalements/{id}/preuves', [CR::class, 'uploadEvidence'])->whereUuid('id')->middleware('throttle:20,1');
    Route::post('signalements/{id}/envoyer', [CR::class, 'submit'])->whereUuid('id')->middleware('throttle:10,1');
    Route::get('messages', [CR::class, 'threads']);
    Route::get('messages/{id}', [CR::class, 'thread'])->whereUuid('id');
    Route::post('messages/{id}', [CR::class, 'reply'])->whereUuid('id')->middleware('throttle:20,1');
    Route::get('avertissements', [CR::class, 'warnings']);
    Route::post('avertissements/{ref}/accuse', [CR::class, 'acknowledge'])->where('ref', '[A-Za-z0-9-]{5,40}');
    Route::get('courriel', [CR::class, 'emailForm']);
    Route::post('courriel', [CR::class, 'saveEmail'])->middleware('throttle:10,1');
    Route::post('deconnexion', [P::class, 'logout']);
});
