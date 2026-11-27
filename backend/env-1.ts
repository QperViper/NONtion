import dotenv from 'dotenv';
import { existsSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// backend/.env es opcional: sin él, nontion funciona 100 % en local y simplemente no sincroniza.
dotenv.config({ path: fileURLToPath(new URL('./.env', import.meta.url)), quiet: true });

/** Carpeta de datos de las instalaciones anteriores a la v1.0.0 (dentro del proyecto). */
const legacyDataDir = fileURLToPath(new URL('./data/', import.meta.url));
const legacyBackupDir = fileURLToPath(new URL('./backups/daily/', import.meta.url));

/** Carpeta de la app por usuario: %LOCALAPPDATA%\NONtion (Windows), ~/Library/Application Support/NONtion (macOS) o ~/.local/share/NONtion. */
function appDir(): string | null {
  if (process.platform === 'win32') return process.env.LOCALAPPDATA ? path.join(process.env.LOCALAPPDATA, 'NONtion') : null;
  if (process.platform === 'darwin') return path.join(os.homedir(), 'Library', 'Application Support', 'NONtion');
  return path.join(process.env.XDG_DATA_HOME || path.join(os.homedir(), '.local', 'share'), 'NONtion');
}

/**
 * Carpeta de datos locales (local_db.json + imágenes).
 * - NONTION_DATA_DIR manda (por ejemplo, para sacarla de una carpeta de OneDrive).
 * - Si existe backend/data/ (instalaciones anteriores), se sigue usando: nada se mueve.
 * - Si no, va en la carpeta de la app del usuario: sobrevive a descargar una versión nueva en otra carpeta.
 */
const app = appDir();
const useLegacy = !!process.env.NONTION_DATA_DIR || existsSync(legacyDataDir) || !app;
export const dataDir = process.env.NONTION_DATA_DIR
  ? path.resolve(process.env.NONTION_DATA_DIR)
  : useLegacy ? legacyDataDir : path.join(app!, 'data');

/** Respaldos diarios: junto a los datos en las instalaciones nuevas; en backend/backups/ en las anteriores. */
export const backupDir = useLegacy ? legacyBackupDir : path.join(app!, 'backups', 'daily');
