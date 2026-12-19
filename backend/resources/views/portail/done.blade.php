@extends('portail.layout')
@section('title', 'Déclaration envoyée')
@section('content')
<h1>Votre déclaration est envoyée</h1>
<p>Votre numéro de dossier :</p>
<p class="ref">{{ $reference }}</p>
<p>Gardez ce numéro. Il vous permet de suivre votre demande. Un SMS de confirmation vous est envoyé.</p>
<p>Ce n'est pas encore un acte de naissance : un agent de la mairie doit d'abord vérifier votre déclaration.</p>
<form method="post" action="/portail/deconnexion">@csrf<button type="submit" class="ghost">Terminer</button></form>
@endsection
