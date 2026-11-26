@extends('portail.layout')
@section('title', 'Conversation')
@section('content')
<h1>Conversation avec la mairie</h1>
@foreach($messages as $m)<section class="result"><p><strong>{{ $m['from'] === 'AGENT' ? 'La mairie' : 'Vous' }}</strong> · {{ $m['at'] }}</p><p>{{ $m['text'] }}</p></section>@endforeach
<form method="post" action="/portail/messages/{{ $id }}">@csrf
  <label for="text">Votre réponse</label><textarea id="text" name="text" rows="4" maxlength="4000" required></textarea>
  <button type="submit">Envoyer</button>
</form>
@endsection
