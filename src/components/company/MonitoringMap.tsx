import { useEffect } from 'react';
import { Circle, CircleMarker, MapContainer, TileLayer, useMap } from 'react-leaflet';
import type { Coordinate } from '@/services/trackingMonitoring';
import 'leaflet/dist/leaflet.css';

function FollowPosition({ lat, lng }: Coordinate) {
    const map = useMap();
    useEffect(() => {
        map.panTo([lat, lng], { animate: false });
    }, [map, lat, lng]);
    return null;
}

export default function MonitoringMap({ coordinate, accuracy }: { coordinate: Coordinate; accuracy: number | null }) {
    const position: [number, number] = [coordinate.lat, coordinate.lng];
    return <div className="relative z-0 isolate h-64 overflow-hidden rounded-xl" aria-label="Mapa de la última posición con coordenadas">
        <MapContainer center={position} zoom={13} scrollWheelZoom={false} className="h-full w-full">
            <FollowPosition {...coordinate} />
            <TileLayer url="https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png"
                attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OSM</a> &copy; CARTO' />
            {accuracy !== null && <Circle center={position} radius={accuracy} pathOptions={{ color: '#2563eb', fillOpacity: 0.12 }} />}
            <CircleMarker center={position} radius={7} className="monitoring-location-marker"
                pathOptions={{ color: '#fff', fillColor: '#2563eb', fillOpacity: 1 }} />
        </MapContainer>
    </div>;
}
