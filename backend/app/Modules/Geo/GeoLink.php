<?php

namespace App\Modules\Geo;

/** Liens de navigation vers le lieu d'un signalement (OpenStreetMap par défaut, cahier 5.11). */
final class GeoLink
{
    /** Emprise approximative du Gabon (miroir de la contrainte de la base) : refuse les coordonnées aberrantes. */
    public static function valid(float $lat, float $lon): bool
    {
        return $lat >= -5.0 && $lat <= 3.0 && $lon >= 8.0 && $lon <= 15.0;
    }

    public static function osm(float $lat, float $lon, int $zoom = 18): string
    {
        return sprintf('https://www.openstreetmap.org/?mlat=%.6f&mlon=%.6f#map=%d/%.6f/%.6f', $lat, $lon, $zoom, $lat, $lon);
    }

    public static function directions(float $lat, float $lon): string
    {
        return sprintf('https://www.openstreetmap.org/directions?to=%.6f%%2C%.6f', $lat, $lon);
    }

    public static function geoUri(float $lat, float $lon): string
    {
        return sprintf('geo:%.6f,%.6f', $lat, $lon);
    }   // ouvre l'application de cartes du téléphone
}
