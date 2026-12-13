# Avium Pop-Up View — `frameworks/base` Minimal Hook Specification (AOSP 17 QPR2)

This document specifies the exact, minimal hook layer to apply to `frameworks/base` so it integrates cleanly with:
- Standalone Platform APEX `com.avium.popupview` (`packages/modules/AviumPopUpView`, `service-avium-popupview.jar` on `SYSTEMSERVERCLASSPATH`)
- Static Shell/SystemUI library `avium-popupview-shell` (`org.avium.shell.popupview.*` + `org.avium.systemui.popupview.*`)

No `org.rising.*` identifiers remain. All legacy A12/13 non-Shell animation code (`WindowChangeAnimationSpecExt`, `SurfaceAnimatorExt`, `ClipRectAnimationF`, `RadiusAnimation`, `SurfaceFreezerExt` reflection, `WindowManagerServiceExt` display-width scaling) is removed.

---

## 0. Copy SPI Files into `frameworks/base`

Copy the three SPI files from `packages/modules/AviumPopUpView/spi/` directly into `frameworks/base/services/core/java/com/android/server/wm/`:
- `PopUpViewManagerInternal.java`
- `PopUpViewWmBridge.java`
- `PopUpViewWmBridgeImpl.java`

---

## 1. `frameworks/base/core/` Hooks

### 1.1 `core/java/android/app/WindowConfiguration.java`
- Add windowing mode constants:
  ```java
  /** @hide */
  public static final int WINDOWING_MODE_PINNED_WINDOW_EXT = 101;
  /** @hide */
  public static final int WINDOWING_MODE_MINI_WINDOW_EXT = 102;
  ```
- Include both in `@WindowingMode` `@IntDef` and `windowingModeToString()`:
  - `WINDOWING_MODE_PINNED_WINDOW_EXT` → `"pinned-window-ext"`
  - `WINDOWING_MODE_MINI_WINDOW_EXT` → `"mini-window-ext"`
- Add helper predicates (`/** @hide */`):
  - `isPinnedExtWindowMode()` / `isPinnedExtWindowMode(int)`
  - `isMiniExtWindowMode()` / `isMiniExtWindowMode(int)`
  - `isPopUpWindowMode()` / `isPopUpWindowMode(int)`
- Update existing helpers:
  - `canResizeTask()`: `|| isPopUpWindowMode()`
  - `isFloating(int)`: `|| isPopUpWindowMode(windowingMode)`
  - `inMultiWindowMode(int)`: `&& !isPopUpWindowMode(windowingMode)` (client apps do not treat Pop-Up View as split-screen)
  - `canReceiveKeys()`: `&& !isPinnedExtWindowMode()`
  - `isAlwaysOnTop()`: `|| isPopUpWindowMode()`

### 1.2 `core/java/android/view/WindowManager.java`
- **A17 QPR2 conflict fix** (`1 << 15` is `TRANSIT_FLAG_AOD_APPEARING`, `1 << 16` is `TRANSIT_FLAG_AVOID_MOVE_TO_FRONT`, `1 << 17` is `TRANSIT_FLAG_DISPLAY_LEVEL_TRANSITION`):
  ```java
  /** @hide */
  int TRANSIT_FLAG_MOVE_TASK_TO_BACK = (1 << 18); // 0x40000
  ```
  Include in `@TransitionFlags` `@IntDef`.
- In `WindowManager.LayoutParams`:
  ```java
  /** @hide */
  public static final int TYPE_MINI_WINDOW_DIMMER = FIRST_SYSTEM_WINDOW + 101;
  /** @hide */
  public static final int TYPE_PINNED_WINDOW_DISMISS_HINT = FIRST_SYSTEM_WINDOW + 102;
  ```
  Include both in `@WindowType` `@IntDef`.

### 1.3 `core/java/android/window/TransitionInfo.java`
- **A17 QPR2 bit-position fix** (`FLAG_FIRST_CUSTOM` moved to `1 << 27` in A17 QPR2 — do NOT shift by 4 which hits sign bit 31!):
  ```java
  /** @hide Pop-Up View transition change flags (bits 27..30, positive int range) */
  public static final int FLAG_SCHEDULE_POP_UP_VIEW = FLAG_FIRST_CUSTOM;
  /** @hide */
  public static final int FLAG_LAUNCH_POP_UP_VIEW_FROM_RECENTS = FLAG_FIRST_CUSTOM << 1;
  /** @hide */
  public static final int FLAG_EXIT_POP_UP_VIEW_BY_DRAG = FLAG_FIRST_CUSTOM << 2;
  /** @hide */
  public static final int FLAG_EXIT_POP_UP_VIEW_DISPLAY_ROTATION = FLAG_FIRST_CUSTOM << 3;
  /** @hide */
  public static final int FLAG_POP_UP_VIEW = FLAG_SCHEDULE_POP_UP_VIEW
          | FLAG_LAUNCH_POP_UP_VIEW_FROM_RECENTS
          | FLAG_EXIT_POP_UP_VIEW_BY_DRAG;
  ```
  Include in `@ChangeFlags` and `flagsToString()` (always check `(flags & FLAG_...) != 0`).
- In `TransitionInfo.Change`:
  - Add `public PopUpView mPopUpView = new PopUpView();`
  - Read/write/copy `mPopUpView` in `Change(Parcel)`, `localRemoteCopy()`, `writeToParcel()`.
  - Add `setPopUpViewInfo(Point startPos, Point endPos, float startScale, float endScale, float startCornerRadius, float endCornerRadius, Rect appBounds, Rect windowCrop, Rect startDragBounds)`.
  - Add nested `public static final class PopUpView implements Parcelable` with those 9 fields (identical layout to `PopUpViewManagerInternal.TransitionData`).

### 1.4 `core/java/android/provider/Settings.java`
- Keep the 5 `Settings.System` keys unchanged so Settings/FeatureSettings stays compatible:
  - `POP_UP_NOTIFICATION_JUMP_PORTRAIT = "pop_up_notification_jump_portrait"`
  - `POP_UP_NOTIFICATION_JUMP_LANDSCAPE = "pop_up_notification_jump_landscape"`
  - `POP_UP_NOTIFICATION_BLACKLIST = "pop_up_notification_blacklist"`
  - `POP_UP_SINGLE_TAP_ACTION = "pop_up_single_tap_action"`
  - `POP_UP_DOUBLE_TAP_ACTION = "pop_up_double_tap_action"`
- (Drop `DISPLAY_WIDTH_CUSTOM` — belonged to deleted `WindowManagerServiceExt`.)

### 1.5 Touch Offset & Client Window Layout Hooks (`core/java/android/view/` & `core/java/android/app/`)
- `core/java/android/view/IWindowSession.aidl`:
  - Add `void getPopUpViewTouchOffset(IWindow window, out float[] offsets);`
- `core/java/android/view/WindowlessWindowManager.java`:
  - Add empty `@Override public void getPopUpViewTouchOffset(IWindow window, float[] offsets) {}`.
- `core/java/android/view/InputChannel.java`:
  - Add `private boolean mServerRetained = false;`, `public void setServerRetained(boolean retained)`, and guard `dispose()` in `writeToParcel` with `if (!mServerRetained && (flags & PARCELABLE_WRITE_RETURN_VALUE) != 0)`.
- `core/java/android/view/MotionEvent.java` + `MotionEventExt.java`:
  - Preserve raw touch coordinate inverse-transform for Pop-Up View windows (`mEventExt.obtain(other)` and `covertRawValue(...)` in `getRawX`/`getRawY`).
- `core/java/android/view/ViewRootImpl.java` + `ViewRootImplExt.java`:
  - Preserve `ViewRootImplExt` calling `mWindowSession.getPopUpViewTouchOffset(mWindow, offsets)` on visibility/config change and applying inverse scale/offset in `WindowInputEventReceiver.onInputEvent`.
  - **Preserve `d51657c3f0c4` null guards** on `mDisplay` in `ViewRootImpl.java` (`setView` & `performConfigurationChange`) and `SurfaceControlViewHost.java` (`mViewRoot.mDisplay != null`).
- `core/java/android/view/WindowLayout.java` + `WindowLayoutExt.java`:
  - Preserve cutout override (`LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES` in Pop-Up mode) and frame computation.
- `core/java/android/app/ActivityOptions.java` + `ActivityOptionsExt.java`:
  - Preserve `hookLauncherSetLaunchBounds()` guard.
- `core/java/android/content/res/Configuration.java` + `ConfigurationExt.java`:
  - Preserve `diffWindowConfiguration()` check in `Configuration.diff()`.

---

## 2. `frameworks/base/services/core/` Hooks

All hooks invoke `PopUpViewManagerInternal.get()` (which is `NO_OP` if the APEX is absent).

### 2.1 `WindowManagerService.java`
- In constructor (right after `mLatencyTracker` / `mSyncEngine` init):
  ```java
  LocalServices.addService(PopUpViewWmBridge.class, new PopUpViewWmBridgeImpl(this));
  ```
- In `systemReady()`:
  ```java
  PopUpViewManagerInternal.get().onSystemReady();
  ```
- In `onUserSwitched()` (inside `synchronized (mGlobalLock)`):
  ```java
  PopUpViewManagerInternal.get().onUserSwitched();
  ```
- In `SettingsObserver.updateForceResizableTasks()`:
  - Keep `mAtmService.mForceResizableActivities = true;` if Pop-Up View resizing for non-resizable apps is enabled.
- (Do NOT add `WindowManagerServiceExt` density scaling.)

### 2.2 `WindowContainer.java`
- Add single opaque state slot (replaces `WindowContainerExt` and `SurfaceFreezerExt`):
  ```java
  @Nullable Object mPopUpState;
  ```
- In `onConfigurationChanged(Configuration newParentConfig)`:
  ```java
  PopUpViewManagerInternal.get().onTaskConfigurationChanged(this);
  ```
- In orientation resolution (`onDescendantOrientationChanged` / `setOrientation` check):
  ```java
  && !PopUpViewManagerInternal.get().setOrientationForPopUp(this, parent)
  ```

### 2.3 `ConfigurationContainer.java`
- `inMultiWindowMode()`:
  ```java
  return WindowConfiguration.inMultiWindowMode(windowingMode)
          || WindowConfiguration.isPopUpWindowMode(windowingMode);
  ```
- Add:
  ```java
  public boolean inPopUpWindowingMode() {
      return WindowConfiguration.isPopUpWindowMode(
              mFullConfiguration.windowConfiguration.getWindowingMode());
  }
  ```

### 2.4 `WindowContainerVisibilityHelperImpl.java` (**A17 QPR2 migration**)
- In `getTaskFragmentVisibility(...)`, right after:
  ```java
  boolean affectsSiblingVisibility = other.asActivityRecord() != null
          || other.matchParentBounds();
  affectsSiblingVisibility &= other.hasFillingContent();
  ```
  add:
  ```java
  final int otherWindowingMode = other.getWindowingMode();
  if (WindowConfiguration.isPopUpWindowMode(otherWindowingMode)) {
      affectsSiblingVisibility = (current.getWindowingMode() == otherWindowingMode);
  }
  ```
  (Note: `fillsParentBounds()` was removed in A17 QPR2; `matchParentBounds()` is used.)

### 2.5 `Task.java`
- In constructor: `PopUpViewManagerInternal.get().onTaskCreated(this);`
- In `removeChild()` (before `removeIfPossible` on last child removal): `PopUpViewManagerInternal.get().onTaskRemoveChild(this);`
- In `onConfigurationChanged()` (around `shouldStartChangeTransition`):
  ```java
  PopUpViewManagerInternal.get().onTaskTransitionFreeze(this);
  if (shouldStartChangeTransition(prevWinMode, mTmpPrevBounds)) {
      mTransitionController.collectVisibleChange(this);
      PopUpViewManagerInternal.get().shouldInitializeChangeTransition(this, prevWinMode);
  }
  ```
- In `onConfigurationChanged()`:
  - When `prevWindowingMode != getWindowingMode()`: `PopUpViewManagerInternal.get().onTaskWindowingModeChanged(this, prevWindowingMode);`
  - When `prevRotation != getWindowConfiguration().getRotation()`: `PopUpViewManagerInternal.get().onTaskRotationChanged(this);`
- In `shouldStartChangeTransition(int prevWinMode, Rect prevBounds)`:
  ```java
  if (PopUpViewManagerInternal.get().shouldStartChangeTransition(prevWinMode, newWinMode)) {
      return true;
  }
  ```
- In `isResizeable(boolean checkPictureInPictureSupport)`: add `|| getWindowConfiguration().isPopUpWindowMode()`.
- In `prepareSurfaces()`:
  ```java
  PopUpViewManagerInternal.get().onTaskPrepareSurfaces(this, getSyncTransaction());
  ```
- In `setWindowingMode(...)`: `PopUpViewManagerInternal.get().onTaskResetBounds(this, currentMode, preferredWindowingMode);`
- In `resumeTopActivityUncheckedLocked(...)`: `if (isFocusableAndVisibleOrPinWindow())` (keep AFTER A17 `mAppLockController` checks!).
- In `moveTaskToFrontLocked(...)`: pass `getDisplayArea().getNonPopUpViewTopRootTask()` to `findEnterPipOnTaskSwitchCandidate(...)`.
- In `moveTaskToBack(Task tr)`:
  - Use `TRANSIT_FLAG_MOVE_TASK_TO_BACK` (`1 << 18`) when creating `new Transition(TRANSIT_TO_BACK, TRANSIT_FLAG_MOVE_TASK_TO_BACK, ...)`.
  - Keep `if (!tr.getWindowConfiguration().isPopUpWindowMode()) { chain.collect(tr); }`.
- In `resetSurfacePositionForAnimationLeash(Transaction t)`:
  ```java
  if (getWindowConfiguration().isPopUpWindowMode()
          || PopUpViewManagerInternal.get().isTryExitWindowingMode()) {
      t.setScale(mSurfaceControl, 1.0f, 1.0f);
  }
  ```

### 2.6 `TaskDisplayArea.java`
- Add `getNonPopUpViewTopRootTask()`.
- **Preserve `be457f85bd` Pinned-above-Mini Z-order** in `getPriority(WindowContainer child)`:
  ```java
  if (rootTask.getWindowConfiguration().isPinnedExtWindowMode()
          && rootTask.isAlwaysOnTop()) {
      return 2;
  }
  ```
- In `getOrCreateRootTask(...)`:
  - Existing candidateTask branch: `&& !PopUpViewManagerInternal.get().getOrCreateRootTask(candidateTask, mDisplayContent, windowingMode)`.
  - Newly built task branch: `PopUpViewManagerInternal.get().setUpRootTask(origTask, mDisplayContent, windowingMode);`.
- In `isWindowingModeSupported(...)`: allow `WindowConfiguration.isPopUpWindowMode(windowingMode)`.

### 2.7 `TaskFragment.java`
- `topRunningActivity(boolean focusableOnly)`: use `r.isFocusableOrPopUpView()`.
- Add `isTopActivityFocusableOrPinWindow()` and `isFocusableAndVisibleOrPinWindow()`.
- `canBeResumed(@Nullable ActivityRecord starting)`: use `isTopActivityFocusableOrPinWindow()`.
- `startPausing(...)`: suppress auto-PiP when `"PopUpWindowController.moveActivityTaskToBackInner".equals(reason)`.
- `supportsMultiWindowInDisplayArea(...)`: return `false` if `getTask().getWindowConfiguration().isPopUpWindowMode() && !ActivityInfo.isResizeableMode(getTask().mResizeMode)`.
- Keep all A17 `mAppLockController` checks intact (never bypass AppLock!).

### 2.8 `ActivityRecord.java`
- Add `isFocusableOrPopUpView()` and `isPopUpView()`.
- `canForceResizeNonResizable(int)`: return `false` when `getWindowConfiguration().isPopUpWindowMode()`.
- `shouldPauseActivity(ActivityRecord)` & `shouldBeResumed(ActivityRecord)`: use `isFocusableOrPopUpView()`.
- `finishIfPossible(...)`: call `PopUpViewManagerInternal.get().onTaskSetFinishTopTask(task, true)` before `adjustFocusToNextFocusableTask`.
- `resolveOverrideConfiguration(...)`: unset resolved override config when parent or self is in Pop-Up mode.
- Do NOT suppress `TRANSIT_CLOSE` via `requestCloseTransitionIfNeeded` — let `PopUpViewTransitionHandler` animate `TRANSIT_CLOSE` cleanly!

### 2.9 `ActivityStarter.java` (**A17 QPR2 `ActionChain` + Entry Animation Fix**)
- In `execute()`, before `onExecutionStarted()`:
  - Build `PopUpViewManagerInternal.ActivityStartRequestData`, call `PopUpViewManagerInternal.get().computeBeforeExecuteRequest(reqData)`, and apply `overrideLaunchWindowingMode` / `createOptionsIfNull` back to `mRequest.activityOptions`.
- **DO NOT suppress `TRANSIT_OPEN` creation** (unlike the old A16 hack)! Let `ActionChain` create/collect `TRANSIT_OPEN` normally so `PopUpViewTransitionHandler` animates cold/warm Pop-Up View launches smoothly.
- In `startActivityInner(...)`: use `!mTargetRootTask.isTopActivityFocusableOrPinWindow()`.
- In `computeLaunchingTaskBounds(...)`: call `PopUpViewManagerInternal.get().computeLaunchParams(mLaunchParams.mWindowingMode, mOptions, targetTask)`; if `true`, set `mLaunchParams.mWindowingMode = WINDOWING_MODE_FULLSCREEN` and `mOptions.setLaunchWindowingMode(WINDOWING_MODE_FULLSCREEN)`.

### 2.10 `Transition.java` & `TransitionController.java` (**A17 QPR2 Conflict Fix**)
- In `Transition.ChangeInfo`:
  - **Conflict fix** (`0x80`/`0x100`/`0x200` are taken in A17 QPR2):
    ```java
    static final int FLAG_CHANGE_SHOULD_SKIP_TRANSITIONS = 0x400;
    ```
  - Add `boolean mIsKeyguardGoingAway; boolean mIsMoveTaskToBack;`.
  - In `getTransitMode(WindowContainer wc)`: keep `|| PopUpViewManagerInternal.get().isLaunchPopUpViewFromRecents()` check.
  - In `getChangeFlags(WindowContainer wc)`: call `PopUpViewManagerInternal.get().computeChangeFlags(...)` and apply `FLAG_CHANGE_SHOULD_SKIP_TRANSITIONS` when `result.shouldSkipTransition` is true.
- In `Transition.calculateTransitionInfo(...)`:
  - Populate `mIsKeyguardGoingAway` (`TRANSIT_FLAG_KEYGUARD_GOING_AWAY`) and `mIsMoveTaskToBack` (`TRANSIT_FLAG_MOVE_TASK_TO_BACK`).
  - Fetch `PopUpViewManagerInternal.TransitionData data = PopUpViewManagerInternal.get().getPopUpViewTransitionData(target)` and call `change.setPopUpViewInfo(...)` when non-null.
  - Honor `FLAG_CHANGE_SHOULD_SKIP_TRANSITIONS` (skip `out.addChange(change)` and skip `buildFinishTransaction`, reparenting keyguard-going-away leash if needed).
  - At end of `calculateTransitionInfo`, call `PopUpViewManagerInternal.get().onCalculateTransitionInfo(targetContainers, targetRotations, targetChangeInfos, out)`.
- In `TransitionController.finishTransition(@NonNull ActionChain chain)`:
  - Call `PopUpViewManagerInternal.get().onFinishTransition();`.
- In `TransitionController.collectVisibleChange(...)`:
  - Skip collecting pop-up leaf tasks during unrelated display/parent collections (`!task.getWindowConfiguration().isPopUpWindowMode()`).
- In `ActionChain.collectClose(...)`: null-guard `if (transition == null) return;`.

### 2.11 Remaining WM / Policy / Input Files (1–5 lines each)
- `services/core/java/com/android/server/input/GestureMonitorSpyWindow.java`: `mClientChannel.setServerRetained(true);`.
- `services/core/java/com/android/server/policy/WindowManagerPolicy.java`: map `TYPE_MINI_WINDOW_DIMMER` to layer `3` in `getWindowLayerFromTypeLw`.
- `services/core/java/com/android/server/wm/AbsAppSnapshotController.java`: skip `captureSnapshot` for `source.getWindowConfiguration().isPopUpWindowMode()` + null guard on `supplier`.
- `services/core/java/com/android/server/wm/ActivityClientController.java`: route `moveActivityTaskToBack` for Pop-Up tasks to `PopUpViewManagerInternal.get().moveActivityTaskToBack(task, MOVE_TO_BACK_NON_USER)`.
- `services/core/java/com/android/server/wm/ActivityMetricsLogger.java`: add `case WINDOWING_MODE_MINI_WINDOW_EXT: case WINDOWING_MODE_PINNED_WINDOW_EXT: break;` to avoid `Slog.wtf`.
- `services/core/java/com/android/server/wm/ActivityTaskManagerService.java`:
  - `startLockTaskMode`: `PopUpViewManagerInternal.get().startLockTaskMode(task);`
  - `enterPictureInPictureMode`: return `false` if `r.isPopUpView()`
  - `onForceStopPackage`: `PopUpViewManagerInternal.get().onForceStopPackage(packageName);`
- `services/core/java/com/android/server/wm/ActivityTaskSupervisor.java`:
  - `canUseActivityOptionsLaunchBounds`: return `true` when `WindowConfiguration.isPopUpWindowMode(windowingMode)`.
  - `startActivityFromRecents`: don't move home forward if launching Pop-Up View; check `PopUpViewManagerInternal.get().startActivityFromRecents(task, activityOptions)`.
- `services/core/java/com/android/server/wm/BackNavigationController.java`:
  - When focused window is Mini Window and `!PopUpViewManagerInternal.get().shouldMiniWindowHandleInput()`, route back navigation to `PopUpViewManagerInternal.get().getTopFullscreenTaskBelowMini()`.
  - Exclude `currentTask.getWindowConfiguration().isMiniExtWindowMode()` from `prepareAnimation`.
- `services/core/java/com/android/server/wm/BLASTSyncEngine.java`: preserve stable mini-window home-sync skip guard.
- `services/core/java/com/android/server/wm/DisplayContent.java`:
  - In `setFocusedApp`: call `onTopAppFocusChanged(newFocus, newTask)`, check `shouldSkipAppFocusChanged(newTask)`, and call `onAppFocusChanged(mFocusedApp, newTask)`.
- `services/core/java/com/android/server/wm/DisplayPolicy.java`:
  - Add package-private/public getters `getLeftGestureInset()` and `getRightGestureInset()`.
  - In `updateSystemUiVisibilityLw` / `updateSystemBarsLw`: query `PopUpViewManagerInternal.get().hasMiniWindow()` and `getDimWinState()`.
- `services/core/java/com/android/server/wm/InsetsPolicy.java`:
  - Call `PopUpViewManagerInternal.get().adjustInsetsForWindow(target, state)`.
  - Accept `inPortPopUpView` flag in `updateSystemBars(...)`.
- `services/core/java/com/android/server/wm/KeyguardController.java`: exclude Pop-Up tasks in `getRootTaskForControllingOccluding`.
- `services/core/java/com/android/server/wm/RecentTasks.java`: return `false` for `WINDOWING_MODE_PINNED_WINDOW_EXT` (101) / `WINDOWING_MODE_MINI_WINDOW_EXT` (102) in `isVisibleRecentTask` switch.
- `services/core/java/com/android/server/wm/RunningTasks.java`: filter Pop-Up tasks when `mFilterOnlyVisibleRecents`.
- `services/core/java/com/android/server/wm/Session.java`: implement `getPopUpViewTouchOffset` delegating to `PopUpViewManagerInternal.get().getPopUpViewTouchOffset(this, window, offsets)`.
- `services/core/java/com/android/server/wm/WindowState.java`:
  - `onParentChanged` / `attach`: `PopUpViewManagerInternal.get().onWindowAdd(newParent, this);`
  - `removeImmediately`: `PopUpViewManagerInternal.get().onWindowRemove(this);`
  - `canAffectSystemUiFlags`: return `false` when `getWindowConfiguration().isPopUpWindowMode()`.
  - `canReceiveKeys`: return `false` when `getWindowConfiguration().isPinnedExtWindowMode()`.
- `services/core/java/com/android/server/wm/WindowSurfacePlacer.java`: `PopUpViewManagerInternal.get().setTryExitWindowingMode(false);`
- `services/core/java/com/android/server/wm/WindowToken.java`: in `assignLayer`, return early if `PopUpViewManagerInternal.get().onWindowTokenAssignLayer(this, t, layer)`.

---

## 3. `packages/SettingsProvider/` Hooks

- `SystemSettings.java`: add `POP_UP_NOTIFICATION_JUMP_PORTRAIT`, `POP_UP_NOTIFICATION_JUMP_LANDSCAPE`, `POP_UP_NOTIFICATION_BLACKLIST` to backup list.
- `SystemSettingsValidators.java`: register validators for all 5 `POP_UP_*` keys (`BOOLEAN_VALIDATOR` x2, `ANY_STRING_VALIDATOR` x1, `ANY_INTEGER_VALIDATOR` x2).

---

## 4. WMShell & SystemUI Hooks (`avium-popupview-shell`)

### 4.1 Build Wiring (No Circular Dependencies)
- `packages/SystemUI/Android.bp`: add `"avium-popupview-shell"` to `SystemUI-core` `static_libs`.
- `libs/WindowManager/Shell/src/com/android/wm/shell/dagger/BaseWMComponent.kt`:
  - Expose `fun getTransitions(): Transitions` (1 line) so `WMShell` in SystemUI can register `org.avium.shell.popupview.PopUpViewTransitionHandler` on `Transitions` without `WindowManager-Shell` depending on `avium-popupview-shell`.
- `packages/SystemUI/src/com/android/systemui/wmshell/WMShell.java`:
  - In `start()`: register `new PopUpViewTransitionHandler(mContext, mTransitions).register()` on Shell main executor (or construct via `WMShellModule` if linking `:avium-popupview-shell-srcs`).

### 4.2 `libs/WindowManager/Shell/` Minimal Fixes
- **`DefaultTransitionHandler.java`**: REMOVE the old hack that skipped `winMode == 102` without animating! `PopUpViewTransitionHandler` now has higher priority and handles `TRANSIT_OPEN`, `TRANSIT_TO_FRONT`, `TRANSIT_CLOSE`, `TRANSIT_TO_BACK`, and `TRANSIT_CHANGE` directly.
- **`RecentsTransitionHandler.java`**: keep `FLAG_EXIT_POP_UP_VIEW_DISPLAY_ROTATION` (`mHasExitPopUpViewDisplayRotate`) check so Recents finishes cleanly on display rotation.
- **`CrossActivityBackAnimation.kt`** (**Bugfix**): fix the original duplicate `enteringTarget` typo so BOTH `enteringTarget` and `closingTarget` are checked:
  ```kotlin
  if (enteringTarget?.windowConfiguration?.isPopUpWindowMode() == true
          || closingTarget?.windowConfiguration?.isPopUpWindowMode() == true) {
      return
  }
  ```
- **`WindowlessSnapshotWindowCreator.java`**: keep `d51657c3f0c4` null check `if (display == null) return;`.

### 4.3 `packages/SystemUI/` Notification Jump Hook
- `StatusBarNotificationActivityStarter.java` (**A17 QPR2 async IPC compatibility**):
  - Hold an instance of `org.avium.systemui.popupview.PopUpViewController` (initialized with `Context`, `mainHandler`, forwarding `UserTracker.Callback` → `onUserChanged(userId)` and `ConfigurationController.ConfigurationListener` → `onConfigChanged(newConfig)`).
  - In `startNotificationIntent(...)`, right where `ActivityOptions` `Bundle options` is constructed (BEFORE calling `sendPendingIntent(...)` so BOTH sync and `Flags.asyncNotificationLaunchIpc()` paths get it!):
    ```java
    final String pkg = entry.getSbn().getPackageName();
    final boolean useMiniWindow = !mKeyguardStateController.isShowing()
            && mPopUpViewController.shouldJumpNotificationWithPopUp(pkg);
    if (useMiniWindow) {
        ActivityOptions newOptions = ActivityOptions.fromBundle(options);
        newOptions.setLaunchWindowingMode(WINDOWING_MODE_MINI_WINDOW_EXT);
        options = newOptions.toBundle();
    }
    ```
  - When `useMiniWindow` is true and sync path runs, return `ActivityManager.START_DELIVERED_TO_TOP` so the shade collapses smoothly without fullscreen launch animation glitch.
- `TaskStackChangeListener.java` / `TaskStackChangeListeners.java`: keep `onTaskFocusChanged(int taskId, boolean focused)` dispatch for Launcher Recents integration.
