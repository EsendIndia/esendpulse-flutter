package com.esendpulse.flutter;

import android.app.job.JobParameters;
import android.app.job.JobService;

/**
 * The periodic pull. It runs in a process the system may have started for it
 * alone, with no Dart, so it reads what the last start remembered.
 */
public class EsendPulsePullJobService extends JobService {
    @Override
    public boolean onStartJob(final JobParameters params) {
        if (!new Store(this).pullNotifications()) return false;
        new Thread(new Runnable() {
            @Override
            public void run() {
                PushPull.pull(getApplicationContext());
                jobFinished(params, false);
            }
        }, "esendpulse-pull").start();
        return true;
    }

    @Override
    public boolean onStopJob(JobParameters params) {
        return false;
    }
}
