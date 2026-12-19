@extends('portail.layout')
@section('title', 'Suivre ma demande')
@section('content')
<h1>Suivre ma demande</h1>
<form method="post" action="/portail/suivi">@csrf
  <label for="reference">Numéro de dossier (reçu par SMS)</label>
  <input id="reference" name="reference" autocomplete="off" value="{{ old('reference', $reference ?? '') }}" required>
  <button type="submit">Voir où en est ma demande</button>
</form>
@if($result)
  <section class="result" aria-live="polite">
  @if($result->r_found)<h2>{{ $words[$result->r_status] ?? $result->r_status }}</h2><p>Dernière mise à jour : {{ $result->r_updated_on }} — {{ $result->r_establishment }}</p>
  @else<h2>Numéro inconnu</h2><p>Vérifiez le numéro. Si le problème continue, rendez-vous à la mairie.</p>@endif
  </section>
@endif
@endsection
