@extends('portail.layout')
@section('title', 'Mes signalements')
@section('content')
<h1>Mes signalements</h1>
@if($sent)<div class="result" role="status"><p>Votre signalement <strong>{{ $sent }}</strong> est envoyé. Vous serez prévenu par SMS à chaque étape.</p></div>@endif
<a class="btn" href="/portail/signalements/nouveau">Signaler un problème</a>
@forelse($reports as $x)
  <section class="result"><h2>{{ $x->r_category }}</h2><p>N° <strong>{{ $x->r_reference }}</strong> · {{ $x->r_status }} · {{ $x->r_evidence }} preuve(s){{ $x->r_located ? ' · localisé' : '' }}</p>
  @if($x->r_public_note)<p>Message de la mairie : {{ $x->r_public_note }}</p>@endif</section>
@empty<p>Aucun signalement pour le moment.</p>@endforelse
<p><a href="/portail/messages">Mes messages</a> · <a href="/portail/avertissements">Mes avertissements</a> · <a href="/portail/courriel">Mon adresse électronique</a></p>
@endsection
