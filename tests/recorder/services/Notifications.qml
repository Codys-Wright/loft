pragma Singleton
import QtQuick
import Quickshell

Singleton {
    function show(n) {
        console.log(`NOTICE ${n.summary}: ${n.body}`);
    }
}
