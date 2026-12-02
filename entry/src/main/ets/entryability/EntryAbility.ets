import { UIAbility } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onWindowStageCreate(stage: window.WindowStage): void {
    stage.loadContent('pages/Index');
    stage.getMainWindow()
      .then((win: window.Window) => win.setWindowLayoutFullScreen(true))
      .catch(() => {});
  }
}
