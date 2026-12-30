// The taskbar touches the edges of the screen, as in Windows. Plasma runs this
// file one time for each user, so a later choice of the user stays. The panel has
// no window yet at that time, so this writes the setting and not panel.floating.
panels().forEach((panel) => {
  const views = ConfigFile('plasmashellrc', 'PlasmaViews');
  ConfigFile(views, 'Panel ' + panel.id).writeEntry('floating', 0);
});
