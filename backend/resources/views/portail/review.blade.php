@extends('portail.layout')
@section('title', 'Vérifiez vos réponses')
@section('content')
<h1>Vérifiez vos réponses</h1>
@if($error)<div class="alert" role="alert"><p>{{ $error }}</p></div>@endif
<dl class="review">
@foreach($labels as $k => $label)<dt>{{ $label }}</dt><dd>{{ $answers[$k] ?? '—' }} <a href="/portail/declarer/{{ $k }}">Modifier</a></dd>@endforeach
</dl>
<form method="post" action="/portail/soumettre">@csrf
  <button type="submit">Envoyer ma déclaration</button>
</form>
<p class="note">Un agent vérifiera votre déclaration. Vous recevrez un SMS à chaque étape.</p>
@endsection
