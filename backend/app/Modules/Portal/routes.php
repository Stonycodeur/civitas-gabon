<?php
use App\Modules\Portal\Http\PortalController as P;
use App\Modules\Portal\Http\PortalHeaders;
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
    Route::get('declarer/{step?}', [P::class, 'step']);
    Route::post('declarer/{step}', [P::class, 'saveStep']);
    Route::post('soumettre', [P::class, 'submit'])->middleware('throttle:5,1');
    Route::get('termine', [P::class, 'done']);
    Route::match(['get', 'post'], 'fin', [P::class, 'logout']);
    Route::post('deconnexion', [P::class, 'logout']);
});
