pragma ComponentBehavior: Bound
import QtQuick
import org.kde.taskmanager as TaskManager

Item {
    id: root
    property bool covered: false

    TaskManager.VirtualDesktopInfo { id: desktops }
    TaskManager.ActivityInfo { id: activities }
    TaskManager.TasksModel {
        id: tasks
        groupMode: TaskManager.TasksModel.GroupDisabled
        filterMinimized: true
        filterByVirtualDesktop: true
        virtualDesktop: desktops.currentDesktop
        filterByActivity: true
        activity: activities.currentActivity
        filterByScreen: true
        screenGeometry: Qt.rect(root.Screen.virtualX, root.Screen.virtualY,
                                root.Screen.width, root.Screen.height)
    }

    function refresh() {
        for (let i = 0; i < windows.count; ++i) {
            if ((windows.objectAt(i) as WindowState)?.coversScreen) {
                covered = true
                return
            }
        }
        covered = false
    }

    component WindowState: QtObject {
        required property var model
        readonly property bool coversScreen: model.IsWindow && !model.IsMinimized
            && (model.IsMaximized || model.IsFullScreen)
        onCoversScreenChanged: Qt.callLater(root.refresh)
    }

    Instantiator {
        id: windows
        model: tasks
        delegate: WindowState {}
        onObjectAdded: Qt.callLater(root.refresh)
        onObjectRemoved: Qt.callLater(root.refresh)
    }
}
