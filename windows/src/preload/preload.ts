import { contextBridge, ipcRenderer } from 'electron';
import { AppSettingsData, IPC_CHANNELS, IslandDisplayState } from '../shared/types';

const api = {
  getState: (): Promise<IslandDisplayState> => ipcRenderer.invoke(IPC_CHANNELS.GET_STATE),
  onStateUpdate: (cb: (state: IslandDisplayState) => void): (() => void) => {
    const handler = (_event: Electron.IpcRendererEvent, state: IslandDisplayState) => cb(state);
    ipcRenderer.on(IPC_CHANNELS.STATE_UPDATE, handler);
    return () => ipcRenderer.removeListener(IPC_CHANNELS.STATE_UPDATE, handler);
  },
  onPlaySound: (cb: (soundId: string) => void): (() => void) => {
    const handler = (_event: Electron.IpcRendererEvent, soundId: string) => cb(soundId);
    ipcRenderer.on(IPC_CHANNELS.PLAY_SOUND, handler);
    return () => ipcRenderer.removeListener(IPC_CHANNELS.PLAY_SOUND, handler);
  },
  sendIslandAction: (payload: Record<string, unknown>): void => {
    ipcRenderer.send(IPC_CHANNELS.ISLAND_ACTION, payload);
  },
  setMouseCapture: (capture: boolean): void => {
    ipcRenderer.send(IPC_CHANNELS.ISLAND_MOUSE_CAPTURE, capture);
  },
  resizeIslandFrame: (payload: {
    displayId: number;
    centerXRatio?: number;
    contentWidth?: number;
    expanded: boolean;
    commit?: boolean;
  }): void => {
    ipcRenderer.send(IPC_CHANNELS.ISLAND_RESIZE_FRAME, payload);
  },
  updateSettings: (patch: Partial<AppSettingsData>): Promise<AppSettingsData> =>
    ipcRenderer.invoke(IPC_CHANNELS.SETTINGS_UPDATE, patch),
  sendSettingsAction: (action: string, payload?: Record<string, unknown>): Promise<unknown> =>
    ipcRenderer.invoke(IPC_CHANNELS.SETTINGS_ACTION, action, payload ?? {}),
  onDetailSession: (cb: (sessionId: string) => void): (() => void) => {
    const handler = (_event: Electron.IpcRendererEvent, sessionId: string) => cb(sessionId);
    ipcRenderer.on(IPC_CHANNELS.DETAIL_SHOW_SESSION, handler);
    return () => ipcRenderer.removeListener(IPC_CHANNELS.DETAIL_SHOW_SESSION, handler);
  },
};

contextBridge.exposeInMainWorld('agentIslandAPI', api);
