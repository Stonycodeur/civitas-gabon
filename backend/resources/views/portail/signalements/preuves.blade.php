@extends('portail.layout')
@section('title', 'Ajouter des preuves')
@section('content')
<h1>Ajoutez une preuve</h1>
@if($reference)<p>Signalement <strong>{{ $reference }}</strong> (pas encore envoyé).</p>@endif
<p>Prenez une photo ou une courte vidéo du problème. Vous pouvez ajouter jusqu'à 5 fichiers (photo JPEG ou PNG, vidéo MP4, ou PDF, 50 Mo au plus chacun).</p>
<form method="post" action="/portail/signalements/{{ $id }}/preuves" enctype="multipart/form-data">@csrf
  <label for="files">Photo, vidéo ou document</label>
  <input id="files" name="files[]" type="file" accept="image/jpeg,image/png,video/mp4,application/pdf" multiple capture="environment" required>
  <button type="submit">Ajouter</button>
</form>
@if($uploaded)<p class="result" role="status">{{ $uploaded }} fichier(s) ajouté(s).</p>
<form method="post" action="/portail/signalements/{{ $id }}/envoyer">@csrf<button type="submit">Envoyer mon signalement</button></form>@endif
<p class="note">Les fichiers sont analysés avant d'être consultés par la mairie. L'agent qui les ouvre est identifié et son accès est enregistré.</p>
@endsection
