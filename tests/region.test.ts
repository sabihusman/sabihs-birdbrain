import { describe, expect, it } from 'vitest';
import { describeRegion, isNearbyQuestion, REGION_CODES, regionFor, roundCoordinate, shapeAskRequest } from '../src/geo/region';

describe('on-device region for Ask', () => {
  it('maps known places to their state/province code', () => {
    const cases: Array<[string, number, number, string]> = [
      ['Des Moines', 41.59, -93.62, 'US-IA'],
      ['Iowa City', 41.66, -91.53, 'US-IA'],
      ['Dubuque (west bank)', 42.5, -90.69, 'US-IA'],
      ['Burlington IA (west bank)', 40.81, -91.12, 'US-IA'],
      ['Fort Madison IA', 40.63, -91.35, 'US-IA'],
      ['Galena IL (in the overlap strip, east of the river)', 42.42, -90.43, 'US-IL'],
      ['Fulton IL (east bank)', 41.87, -90.16, 'US-IL'],
      ['Macomb IL (in the overlap strip)', 40.46, -90.67, 'US-IL'],
      ['Chicago', 41.88, -87.63, 'US-IL'],
      ['Springfield IL', 39.8, -89.65, 'US-IL'],
      ['Seattle', 47.61, -122.33, 'US-WA'],
      ['Spokane', 47.66, -117.43, 'US-WA'],
      ['Calgary', 51.05, -114.07, 'CA-AB'],
      ['Edmonton', 53.55, -113.49, 'CA-AB'],
      ['Toronto', 43.65, -79.38, 'CA-ON'],
      ['Ottawa', 45.42, -75.7, 'CA-ON'],
      ['Thunder Bay', 48.38, -89.25, 'CA-ON'],
      ['Kenora (north-west Ontario)', 49.77, -94.49, 'CA-ON'],
      ['Sudbury', 46.49, -80.99, 'CA-ON'],
    ];
    for (const [name, lat, lon, code] of cases) expect(regionFor(lat, lon), name).toBe(code);
  });

  it('is "none" outside every box, including neighbours the boxes were trimmed to exclude', () => {
    const outside: Array<[string, number, number]> = [
      ['Minneapolis', 44.98, -93.27],
      ['Grand Portage MN (below the Superior box)', 47.96, -89.68],
      ['Duluth', 46.79, -92.1],
      ['Milwaukee', 43.04, -87.91],
      ['Grand Rapids MI', 42.96, -85.67],
      ['Portland OR', 45.52, -122.68],
      ['Vancouver BC', 49.28, -123.12],
      ['Regina SK', 50.45, -104.62],
      ['Montreal', 45.5, -73.57],
      ['London', 51.5, -0.12],
      ['null island', 0, 0],
    ];
    for (const [name, lat, lon] of outside) expect(regionFor(lat, lon), name).toBe('none');
    expect(regionFor(Number.NaN, 0)).toBe('none');
    expect(regionFor(41.6, Number.POSITIVE_INFINITY)).toBe('none');
  });

  it('follows the Ontario border: neighbours across the lakes and rivers are not Ontario', () => {
    const ontario: Array<[string, number, number]> = [
      ['Windsor', 42.3149, -83.0364],
      ['Amherstburg', 42.1, -83.105],
      ['Leamington', 42.053, -82.6],
      ['Sarnia', 42.974, -82.406],
      ['London ON', 42.984, -81.245],
      ['Port Dover', 42.787, -80.2],
      ['Fort Erie', 42.9, -78.933],
      ['Niagara Falls ON', 43.0896, -79.0849],
      ['St Catharines', 43.159, -79.247],
      ['Hamilton', 43.256, -79.87],
      ['Kingston', 44.231, -76.486],
      ['Gananoque', 44.33, -76.16],
      ['Brockville', 44.59, -75.684],
      ['Prescott', 44.712, -75.514],
      ['Cornwall', 45.021, -74.73],
      ['Hawkesbury', 45.607, -74.604],
      ['Pembroke', 45.823, -77.11],
      ['North Bay', 46.309, -79.461],
      ['Sault Ste Marie ON', 46.522, -84.346],
      ['Timmins', 48.477, -81.33],
      ['Gore Bay (Manitoulin Island)', 45.917, -82.467],
      ['Wawa', 47.993, -84.77],
    ];
    const neighbours: Array<[string, number, number]> = [
      ['Ithaca NY', 42.444, -76.5019],
      ['Buffalo NY', 42.886, -78.878],
      ['Grand Island NY', 43.02, -78.96],
      ['Niagara Falls NY', 43.0945, -79.045],
      ['Rochester NY', 43.157, -77.615],
      ['Syracuse NY', 43.048, -76.147],
      ['Watertown NY', 43.975, -75.911],
      ['Cape Vincent NY', 44.128, -76.333],
      ['Alexandria Bay NY', 44.336, -75.918],
      ['Ogdensburg NY', 44.694, -75.486],
      ['Massena NY', 44.928, -74.892],
      ['Erie PA', 42.129, -80.085],
      ['Scranton PA', 41.409, -75.662],
      ['Cleveland OH', 41.499, -81.695],
      ['Ashtabula OH', 41.865, -80.79],
      ['Toledo OH', 41.654, -83.536],
      ['Detroit MI', 42.3314, -83.0458],
      ['Ann Arbor MI', 42.281, -83.743],
      ['Port Huron MI', 42.971, -82.425],
      ['Alpena MI', 45.062, -83.433],
      ['Sault Ste Marie MI', 46.495, -84.345],
      ['Gatineau QC', 45.477, -75.701],
      ['Rouyn-Noranda QC', 48.236, -79.023],
    ];
    for (const [name, lat, lon] of ontario) expect.soft(regionFor(lat, lon), name).toBe('CA-ON');
    for (const [name, lat, lon] of neighbours) expect.soft(regionFor(lat, lon), name).toBe('none');
  });

  it('rounds to one decimal (about 10 km) and never sends more precision', () => {
    expect(roundCoordinate(41.6611)).toBe(41.7);
    expect(roundCoordinate(-91.5302)).toBe(-91.5);
    expect(roundCoordinate(41.65)).toBe(41.7);
    expect(roundCoordinate(0)).toBe(0);
    for (const x of [41.6611, -91.5302, 12.3456789, -0.04]) expect(Math.round(roundCoordinate(x) * 10) === roundCoordinate(x) * 10).toBe(true);
  });

  it('recognises nearby questions by their wording', () => {
    for (const q of ['Has it been seen near me?', 'Any sightings nearby?', 'Is it around here in winter?', 'Is it common in my area?', 'Are they local?', 'Seen in this county lately?', 'close by?', 'NEAR here?']) expect(isNearbyQuestion(q), q).toBe(true);
    for (const q of ['What does it eat?', 'How does it sing?', 'Is it nearly extinct?', 'Is it a close relative of the thrush?', 'Where does it nest?']) expect(isNearbyQuestion(q), q).toBe(false);
  });

  it('shapes the request: region always, the rounded point only for nearby questions with a position', () => {
    const here = { lat: 41.6611, lon: -91.5302 };
    expect(shapeAskRequest('Turdus migratorius', 'What does it eat?', here)).toEqual({ species: 'Turdus migratorius', question: 'What does it eat?', region: 'US-IA' });
    expect(shapeAskRequest('Turdus migratorius', 'Seen near me?', here)).toEqual({ species: 'Turdus migratorius', question: 'Seen near me?', region: 'US-IA', near: { lat: 41.7, lon: -91.5 } });
    expect(shapeAskRequest('Turdus migratorius', 'Seen near me?', null)).toEqual({ species: 'Turdus migratorius', question: 'Seen near me?', region: 'none' });
    expect(shapeAskRequest('Turdus migratorius', 'Seen near me?', { lat: 51.5, lon: -0.12 })).toEqual({ species: 'Turdus migratorius', question: 'Seen near me?', region: 'none', near: { lat: 51.5, lon: -0.1 } });
    const json = JSON.stringify(shapeAskRequest('X y', 'near me', here));
    expect(json).not.toContain('41.6611');
    expect(json).not.toContain('91.5302');
    expect(REGION_CODES).toEqual(['US-IA', 'US-IL', 'US-WA', 'CA-AB', 'CA-ON']);
    expect(describeRegion('US-IA')).toBe('Iowa (US-IA)');
    expect(describeRegion('none')).toContain('outside Iowa');
  });
});
