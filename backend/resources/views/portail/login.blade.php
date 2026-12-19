@extends('portail.layout')
@section('title', 'Connexion')
@section('content')
<h1>Entrez votre numéro de téléphone</h1>
<p>Nous vous enverrons un code par SMS. Il ne sert qu'à vous reconnaître.</p>
<form method="post" action="/portail/connexion">@csrf
  <label for="phone">Numéro de téléphone</label>
  <input id="phone" name="phone" type="tel" inputmode="tel" autocomplete="tel" value="{{ old('phone') }}" required>
  <button type="submit">Recevoir le code</button>
</form>
@endsection
