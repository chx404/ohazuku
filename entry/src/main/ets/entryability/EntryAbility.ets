import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    const logLoadError = (err: BusinessError): void => {
      console.error('[OZPROBE] failed to load Index, code=' + String(err.code));
    };
    try {
      stage.loadContent('pages/Index').catch(logLoadError);
    } catch (err) {
      logLoadError(err as BusinessError);
    }
    stage.getMainWindow()
      .then((win: window.Window) => win.setWindowLayoutFullScreen(true))
      .catch(() => {});
  }
}
