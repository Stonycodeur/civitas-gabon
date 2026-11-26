@extends('portail.layout')
@section('title', 'Accueil')
@section('content')
<h1>Que voulez-vous faire ?</h1>
<nav class="tiles" aria-label="Démarches">
  <a class="tile" href="/portail/declarer"><span aria-hidden="true">👶</span> Déclarer une naissance</a>
  <a class="tile" href="/portail/suivi"><span aria-hidden="true">🔎</span> Suivre ma demande</a>
  <a class="tile" href="/portail/signalements/nouveau"><span aria-hidden="true">📢</span> Signaler un problème</a>
  <a class="tile" href="/portail/verifier"><span aria-hidden="true">✅</span> Vérifier un document</a>
</nav>
<p class="note">La déclaration d'une naissance est gratuite. Une déclaration envoyée ici sera vérifiée par un agent de la mairie : ce n'est pas encore un acte officiel.</p>
@endsection
