function record = export_motion_lab_json(csvPath, jsonPath, trialId, side)
%EXPORT_MOTION_LAB_JSON Convert a SensorMetrics pose_metrics.csv independently.
%  export_motion_lab_json("pose_metrics.csv", "trial.json", "trial-id", "right")
%  Time remains in the source CSV's time base. Arm offsets are right-multiplied
%  by the Motion Lab consumer; the original sensor quaternions are preserved.
arguments
    csvPath (1,1) string
    jsonPath (1,1) string
    trialId (1,1) string
    side (1,1) string = "right"
end
if ~ismember(side, ["left", "right"]) || strlength(strtrim(trialId)) == 0
    error('ImuRenderLab:Metadata', 'Specify a non-empty ID and left or right side.');
end
source = readtable(csvPath, 'VariableNamingRule', 'preserve');
headers = lower(string(source.Properties.VariableNames));
segments = ["trunk", "upperArm", "forearm"];
qHeaders = strings(3,4);
for sensor = 1:3
    qHeaders(sensor,:) = "q" + sensor + "_" + ["w", "x", "y", "z"];
end
[has, idx] = ismember(["time_s", reshape(qHeaders.',1,[])], headers);
if ~all(has) || height(source) == 0
    error('ImuRenderLab:Columns', 'Expected nonempty time_s and q1_w through q3_z columns.');
end
values = source{:, idx};
times = values(:,1);
if any(~isfinite(times)) || any(diff(times) <= 0)
    error('ImuRenderLab:Timestamps', 'Timestamps must strictly increase and be finite.');
end
body = false(height(source),1);
if any(headers == "body_valid")
    body = ismember(lower(string(source{:, headers == "body_valid"})), ["1","true"]);
end
fixtureCols = startsWith(headers, "fixture_") & endsWith(headers, "_deg");
fixture = any(isfinite(str2double(string(source{:, fixtureCols}))), 2);
origin = "matlab-unverified";
valid = true(height(source),1);
if any(body)
    origin = "matlab-body";
    valid = body;
elseif any(fixture)
    origin = "matlab-fixture";
    valid = fixture;
end
if any(headers == "pose_valid")
    valid = ismember(lower(string(source{:, headers == "pose_valid"})), ["1","true"]);
end
phases = strings(height(source),1);
if any(headers == "phase")
    phases = string(source{:, headers == "phase"});
    phases(ismissing(phases)) = "";
end
events = {};
samples = cell(height(source),1);
anyQuaternion = false;
for row = 1:height(source)
    phase = phases(row);
    if phase ~= "" && (row == 1 || phase ~= phases(row-1))
        if ~ismember(phase, ["REST","REACH","LIFT_TRANSFER","RETURN"])
            error('ImuRenderLab:Phase', 'CSV row %d has an invalid phase.', row+1);
        end
        events{end+1,1} = struct('t', times(row), 'phase', phase); %#ok<AGROW>
    end
    q = struct();
    if valid(row)
        for sensor = 1:3
            quaternion = values(row, 2 + (sensor-1)*4 : 5 + (sensor-1)*4);
            if all(isnan(quaternion))
                continue
            end
            lengthQ = norm(quaternion);
            if any(~isfinite(quaternion)) || abs(lengthQ - 1) > .02
                error('ImuRenderLab:Quaternion', 'CSV row %d has an invalid %s quaternion.', row+1, segments(sensor));
            end
            q.(segments(sensor)) = quaternion / lengthQ;
            anyQuaternion = true;
        end
    end
    samples{row} = struct('t', times(row), 'q', q);
end
if ~anyQuaternion
    error('ImuRenderLab:NoPose', 'No segment orientations in this trial.');
end
distal = [sqrt(.5), 0, -sqrt(.5), 0];
identity = [1, 0, 0, 0];
neutral = struct('trunk', identity, 'upperArm', identity, 'forearm', identity);
offsets = struct('trunk', identity, 'upperArm', distal, 'forearm', distal);
calibration = struct('neutral', neutral, 'offsets', offsets);
metadata = struct('subject', "", 'notes', "", 'mode', "forward-reach", 'origin', origin, 'events', {events});
record = struct('schema', "motion-lab-imu/v1", 'trialId', trialId, 'side', side, ...
    'calibration', calibration, 'samples', {samples}, 'imuLab', metadata);
if isfile(jsonPath)
    error('ImuRenderLab:Output', 'Output already exists. Choose another path.');
end
file = fopen(jsonPath, 'w', 'n', 'UTF-8');
if file < 0
    error('ImuRenderLab:Output', 'Could not open the requested JSON path.');
end
cleanup = onCleanup(@() fclose(file)); %#ok<NASGU>
fprintf(file, '%s\n', jsonencode(record));
end
