@extends('portail.layout')
@section('title', 'Mon adresse électronique')
@section('content')
<h1>Recevoir des courriels de la mairie</h1>
@if(session('done'))<div class="result" role="status"><p>{{ session('done') }}</p></div>@endif
<form method="post" action="/portail/courriel">@csrf
  <label for="email">Votre adresse électronique</label><input id="email" name="email" type="email" autocomplete="email" required>
  <label class="choice"><input type="checkbox" name="consent" value="1" required> J'accepte de recevoir des courriels de la mairie (3 par jour au plus).</label>
  <button type="submit">Enregistrer</button>
</form>
<form method="post" action="/portail/courriel">@csrf<input type="hidden" name="action" value="remove"><button type="submit" class="ghost">Supprimer mon adresse</button></form>
@endsection
