// Jenkins runs this at startup. Every 10 seconds it writes "busy" or "idle"
// to a file, so the server knows when it may power off. No API token needed.
import java.util.concurrent.TimeUnit
import jenkins.model.Jenkins
import jenkins.util.Timer

def check = {
    try {
        def jenkins = Jenkins.get()
        boolean busy = jenkins.queue.items.length > 0 ||
            jenkins.computers.any { !it.isIdle() }
        new File(jenkins.rootDir, "busy-status").text = busy ? "busy" : "idle"
    } catch (Throwable t) {
        println "busy_status: ${t}"
    }
}

Timer.get().scheduleWithFixedDelay(check as Runnable, 5, 10, TimeUnit.SECONDS)
