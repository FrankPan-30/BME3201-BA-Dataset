import type { ImuTrial } from './trial.ts';

function openArchive() {
  return new Promise<IDBDatabase>((resolve, reject) => {
    const request = indexedDB.open('bme3201-imu-render-lab', 1);
    request.onupgradeneeded = () => request.result.createObjectStore('trials', { keyPath: 'id' });
    request.onerror = () => reject(request.error);
    request.onblocked = () => reject(new Error('Trial archive is open in an older tab. Close it and retry.'));
    request.onsuccess = () => resolve(request.result);
  });
}

async function query<T>(mode: IDBTransactionMode, action: (store: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  const db = await openArchive();
  try {
    return await new Promise<T>((resolve, reject) => {
      const transaction = db.transaction('trials', mode);
      const request = action(transaction.objectStore('trials'));
      transaction.oncomplete = () => resolve(request.result);
      transaction.onabort = () => reject(transaction.error ?? request.error ?? new Error('Trial archive transaction interrupted.'));
      transaction.onerror = () => reject(transaction.error ?? request.error);
    });
  } finally {
    db.close();
  }
}

export const saveTrial = (trial: ImuTrial) => query('readwrite', (store) => store.put(trial));
export const deleteTrial = (id: string) => query('readwrite', (store) => store.delete(id));
export async function listTrials() {
  const trials = await query<ImuTrial[]>('readonly', (store) => store.getAll());
  return trials.sort((a, b) => b.created.localeCompare(a.created));
}
