// NONtion v1.0.0
// Configura el modo de NONtion desde el instalador (NONtion.cmd). No abre local_db.json.
//   estado    → imprime "local" o "supabase <url>"
//   conectar  → prueba NONTION_SETUP_URL + NONTION_SETUP_KEY y, si responde, los guarda en backend/.env
//               (vacíos = reutiliza los que quedaron guardados al pasar a modo local)
//   local     → desactiva la sincronización (las líneas de Supabase quedan comentadas, no se borran)
// La clave se recibe por variable de entorno, no como argumento, para que no aparezca en la lista de procesos.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { RemoteError, SupabaseRemote } from './sync.ts';

const envFile = fileURLToPath(new URL('./.env', import.meta.url));
const OFF = '# (modo local) ';
const KEYS = ['SUPABASE_URL', 'SUPABASE_SECRET_KEY'];

const readLines = () => existsSync(envFile) ? readFileSync(envFile, 'utf8').split(/\r?\n/) : [];
const value = (lines: string[], key: string, off = false) => {
  const prefix = (off ? OFF : '') + key + '=';
  const line = lines.find(l => l.trim().startsWith(prefix));
  return line ? line.trim().slice(prefix.length).trim().replace(/^(['"])(.*)\1$/, '$2') : '';
};
const save = (lines: string[]) => {
  while (lines.length && !lines[lines.length - 1].trim()) lines.pop();
  writeFileSync(envFile, lines.join('\r\n') + '\r\n');
};
/** Reemplaza (o agrega) las líneas de Supabase, activas o comentadas. */
function setCloud(lines: string[], url: string, key: string, active: boolean) {
  const rest = lines.filter(l => !KEYS.some(k => l.trim().startsWith(k + '=') || l.trim().startsWith(OFF + k + '=')));
  while (rest.length && !rest[rest.length - 1].trim()) rest.pop();
  if (!rest.length) rest.push('# NONtion · creado por NONtion.cmd. No subas este archivo a GitHub (ya está en .gitignore).');
  const prefix = active ? '' : OFF;
  return [...rest, `${prefix}SUPABASE_URL=${url}`, `${prefix}SUPABASE_SECRET_KEY=${key}`];
}

const command = process.argv[2];
const lines = readLines();

if (command === 'estado') {
  const url = value(lines, 'SUPABASE_URL');
  console.log(url && value(lines, 'SUPABASE_SECRET_KEY') ? `supabase ${url}` : 'local');
} else if (command === 'local') {
  const url = value(lines, 'SUPABASE_URL') || value(lines, 'SUPABASE_URL', true);
  const key = value(lines, 'SUPABASE_SECRET_KEY') || value(lines, 'SUPABASE_SECRET_KEY', true);
  if (url || key) save(setCloud(lines, url, key, false));
  console.log('Modo local activado: NONtion ya no sincroniza. Tus datos siguen en este equipo.');
} else if (command === 'conectar') {
  const url = (process.env.NONTION_SETUP_URL?.trim() || value(lines, 'SUPABASE_URL') || value(lines, 'SUPABASE_URL', true)).replace(/\/+$/, '');
  const key = process.env.NONTION_SETUP_KEY?.trim() || value(lines, 'SUPABASE_SECRET_KEY') || value(lines, 'SUPABASE_SECRET_KEY', true);
  if (!/^https:\/\/[^\s/]+/i.test(url) || !key) {
    console.log('Falta la URL (https://….supabase.co) o la clave secreta (sb_secret_…).');
    process.exit(1);
  }
  if (key.startsWith('sb_publishable_')) {
    console.log('Esa es la clave pública. Usa la Secret key (sb_secret_…): Supabase → Project Settings → API Keys.');
    process.exit(1);
  }
  try {
    await new SupabaseRemote(url, key).versions('workspace_settings');
  } catch (error) {
    const e = error as RemoteError;
    const reason = e.code === 'PGRST205' || e.code === '42P01' || /does not exist|schema cache/i.test(e.message)
      ? 'El proyecto no tiene las tablas de NONtion. En Supabase → SQL Editor ejecuta, en orden, los archivos de backend/migrations (001 → 004).'
      : e.offline ? 'No hay conexión con esa URL. Revisa la dirección y tu internet.'
      : /invalid api key|jwt|401|unauthor/i.test(e.message) ? 'Supabase rechazó la clave. Copia de nuevo la Secret key.'
      : e.message;
    console.log(`No se pudo conectar: ${reason}`);
    process.exit(1);
  }
  save(setCloud(lines, url, key, true));
  console.log(`Conectado a ${url}. La clave quedó solo en backend/.env (no se sube a GitHub).`);
} else {
  console.log('Uso: cloud-setup.ts estado | conectar | local');
  process.exit(2);
}
