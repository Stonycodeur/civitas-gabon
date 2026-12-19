@extends('portail.layout')
@section('title', 'Signaler un problème')
@section('content')
<h1>Signaler un problème</h1>
<p class="note">Une preuve (photo, vidéo ou document) sera demandée à l'étape suivante : elle est obligatoire.</p>
<form method="post" action="/portail/signalements">@csrf
  <label for="category">De quoi s'agit-il ?</label>
  <select id="category" name="category" required>
    <option value="">Choisissez…</option>
    @foreach($categories as $c)<option value="{{ $c->code }}" data-loc="{{ $c->requires_location ? '1' : '0' }}" @selected(old('category') === $c->code)>{{ $c->label }}</option>@endforeach
  </select>
  <label for="description">Décrivez le problème</label>
  <textarea id="description" name="description" rows="5" minlength="10" maxlength="4000" required>{{ old('description') }}</textarea>
  <fieldset><legend>Où se trouve le problème ?</legend>
    <button type="button" class="ghost" id="geo-btn" hidden>📍 Utiliser ma position actuelle</button>
    <p id="geo-status" class="note" role="status"></p>
    <input type="hidden" name="latitude" id="latitude" value="{{ old('latitude') }}"><input type="hidden" name="longitude" id="longitude" value="{{ old('longitude') }}"><input type="hidden" name="accuracy_m" id="accuracy_m" value="{{ old('accuracy_m') }}">
    <label for="location_note">Repère pour retrouver l'endroit (facultatif)</label>
    <input id="location_note" name="location_note" maxlength="300" value="{{ old('location_note') }}" autocomplete="off">
  </fieldset>
  <p class="note">Pour un problème de voirie, d'éclairage ou de propreté, la position est obligatoire : placez-vous sur place avant d'appuyer sur le bouton.</p>
  <button type="submit">Continuer vers les preuves</button>
</form>
@endsection
