@extends('portail.layout')
@section('title', 'Code reçu par SMS')
@section('content')
<h1>Entrez le code reçu par SMS</h1>
<form method="post" action="/portail/connexion/code">@csrf
  <label for="code">Code à 6 chiffres</label>
  <input id="code" name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="12" required>
  <button type="submit">Continuer</button>
</form>
<p><a href="/portail/connexion">Je n'ai pas reçu de code</a></p>
@endsection
