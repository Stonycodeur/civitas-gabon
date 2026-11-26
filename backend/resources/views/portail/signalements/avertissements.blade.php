@extends('portail.layout')
@section('title', 'Mes avertissements')
@section('content')
<h1>Avertissements de la mairie</h1>
@forelse($warnings as $w)
  <section class="result"><h2>{{ $w->level === 'MISE_EN_DEMEURE' ? 'Mise en demeure' : ($w->level === 'AVERTISSEMENT' ? 'Avertissement' : 'Information') }} — {{ $w->ref }}</h2>
  <p><strong>{{ $w->subject }}</strong></p><p>{{ $w->body }}</p>
  @if($w->deadline)<p>À faire avant le : <strong>{{ $w->deadline }}</strong></p>@endif
  @if($w->status === 'ISSUED')<form method="post" action="/portail/avertissements/{{ $w->ref }}/accuse">@csrf<button type="submit">J'ai bien reçu ce courrier</button></form><p class="note">Accuser réception ne veut pas dire que vous reconnaissez les faits.</p>
  @else<p>Réception confirmée.</p>@endif</section>
@empty<p>Aucun avertissement.</p>@endforelse
@endsection
