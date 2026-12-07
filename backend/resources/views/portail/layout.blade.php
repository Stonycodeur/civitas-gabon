<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="theme-color" content="#0b6b3a">
<title>@yield('title', 'CIVITAS-GABON')</title>
<link rel="stylesheet" href="/portail/portail.css">
<link rel="manifest" href="/portail/manifest.webmanifest">
@if($kiosk)<meta http-equiv="refresh" content="90;url=/portail/fin">@endif
</head>
<body>
<a class="skip" href="#main">Aller au contenu</a>
<header><a href="/portail" class="brand">République gabonaise · État civil</a></header>
<main id="main">
@if($errors->any())<div class="alert" role="alert">@foreach($errors->all() as $e)<p>{{ $e }}</p>@endforeach</div>@endif
@yield('content')
</main>
<footer><p>Besoin d'aide ? Rendez-vous à la mairie ou auprès d'un agent relais.</p></footer>
<script src="/portail/portail.js" defer></script>
</body>
</html>
