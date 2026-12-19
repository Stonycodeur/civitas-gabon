@extends('portail.layout')
@section('title', 'Mes messages')
@section('content')
<h1>Mes messages</h1>
@forelse($threads as $t)<section class="result"><h2><a href="/portail/messages/{{ $t->r_id }}">{{ $t->r_subject }}</a></h2><p>{{ $t->r_status === 'OPEN' ? 'Conversation ouverte' : 'Conversation fermée' }}</p></section>
@empty<p>Aucun message.</p>@endforelse
<p><a href="/portail/signalements">Mes signalements</a></p>
@endsection
