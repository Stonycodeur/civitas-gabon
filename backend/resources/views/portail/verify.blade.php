@extends('portail.layout')
@section('title', 'Vérifier un document')
@section('content')
<h1>Vérifier un document</h1>
<form method="post" action="/portail/verifier">@csrf
  <label for="code">Code de vérification (20 caractères, au dos du document)</label>
  <input id="code" name="code" autocomplete="off" inputmode="text" value="{{ old('code') }}" required>
  <button type="submit">Vérifier</button>
</form>
@if($result)
  <section class="result" aria-live="polite">
  @if($result->status === 'VALIDE')<h2>Document authentique</h2><p>{{ $result->type_name }} délivré le {{ $result->issued_on }} par {{ $result->establishment_name }}.</p>
  @elseif($result->status === 'REMPLACE')<h2>Document remplacé</h2><p>Une version plus récente de l'acte existe. Demandez un nouveau document à la mairie.</p>
  @elseif($result->status === 'NON_SIGNE')<h2>Document non signé</h2><p>Ce document n'est pas valable. Rapprochez-vous de la mairie.</p>
  @else<h2>Code inconnu</h2><p>Vérifiez le code. S'il est correct, ce document n'est pas authentique : signalez-le à la mairie.</p>@endif
  </section>
@endif
@endsection
