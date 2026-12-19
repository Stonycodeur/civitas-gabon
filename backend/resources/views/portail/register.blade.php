@extends('portail.layout')
@section('title', 'Où habitez-vous ?')
@section('content')
<h1>Où habitez-vous ?</h1>
<form method="post" action="/portail/inscription">@csrf
  <label for="territory">Votre commune, arrondissement ou quartier</label>
  <select id="territory" name="territory" required>
    <option value="">Choisissez…</option>
    @foreach($territories as $t)<option value="{{ $t->r_id }}">{{ $t->r_name }}</option>@endforeach
  </select>
  <button type="submit">Continuer</button>
</form>
@endsection
