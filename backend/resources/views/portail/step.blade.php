@extends('portail.layout')
@section('title', $question)
@section('content')
<p class="progress">Question {{ $n }} sur {{ $total }}</p>
<form method="post" action="/portail/declarer/{{ $step }}">@csrf
  <h1 id="q">{{ $question }}</h1>
  <button type="button" class="ghost" data-speak="q" hidden>🔊 Écouter la question</button>
  @if($type === 'text' || $type === 'place')
    <input name="answer" value="{{ old('answer', $value) }}" autocomplete="off" aria-labelledby="q" required>
  @elseif($type === 'date')
    <input name="answer" type="date" value="{{ old('answer', $value) }}" max="{{ date('Y-m-d') }}" aria-labelledby="q" required>
  @else
    <fieldset aria-labelledby="q">
    @foreach(explode('|', $type) as $opt)@php([$k, $l] = explode('=', $opt))
      <label class="choice"><input type="radio" name="answer" value="{{ $k }}" @checked(old('answer', $value) === $k) required> {{ $l }}</label>
    @endforeach
    </fieldset>
  @endif
  <div class="actions">
    @if($prev)<a class="btn ghost" href="/portail/declarer/{{ $prev }}">Retour</a>@endif
    <button type="submit">Continuer</button>
  </div>
</form>
<p class="note">Vos réponses sont enregistrées au fur et à mesure : vous pouvez reprendre plus tard.</p>
@endsection
