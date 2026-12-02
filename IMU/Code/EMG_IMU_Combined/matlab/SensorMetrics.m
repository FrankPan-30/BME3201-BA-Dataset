classdef SensorMetrics < handle
    % Causal engineering measurements. Anatomical outputs require explicit
    % six-face, gyro and sensor-to-segment calibration. Wear preview is separate.
    properties (SetAccess=private)
        Calibration
        Quaternions=repmat([1 0 0 0],3,1) % sensor -> common Z-up frame
        PoseState='Needs calibration'
        EMGState=repmat({'Not acquired'},1,6)
        Envelope=nan(1,6)
        Normalized=nan(1,6)
        Active=false(1,6)
        ElbowDeg=NaN
        ElevationDeg=NaN
        LateralDeg=NaN
        BenchRelativeDeg=NaN
        PreviewAngles=nan(1,3) % explicitly separate from calibrated anatomical results
        FixtureAngles=nan(1,3) % real bench IMUs, simulated segments; never participant metrics
        CalibrationDiagnostics=struct()
        Phase='REST'
        CalibrationMessage='No calibration running'
        Events=struct('time_s',{},'host_s',{},'kind',{},'source',{},'candidate_s',{},'confirmation_s',{})
        Trials=struct([])
        LastTrial=struct()
    end
    properties (Dependent,SetAccess=private)
        PoseHistory
        EnvelopeHistory
    end
    properties (Access=private)
        PoseData=nan(60000,24)
        PoseCount=0
        EnvelopeData=nan(60000,13)
        EnvelopeCount=0
        LastIMUTime=NaN
        LastEMGTime=NaN
        RawRing=zeros(0,20)
        Request=[]
        ReferenceTime=NaN
        ReferenceKind='none'
        ReferenceIssue=''
        LongAxes=repmat([1;0;0],1,3)
        BenchZero=eye(3)
        Side=-1
        FilterMode='?'
        HPB
        HPA
        LPB
        LPA
        HPZ=zeros(2,6)
        LPZ=zeros(2,6)
        RMSZ=zeros(99,6)
        Warm=zeros(1,6)
        InputSamples=0
        EnterTime=nan(1,6)
        ExitTime=nan(1,6)
        Trial=[]
    end
    methods
        function value=get.PoseHistory(obj),value=obj.PoseData(1:obj.PoseCount,:);end
        function value=get.EnvelopeHistory(obj),value=obj.EnvelopeData(1:obj.EnvelopeCount,:);end
        function value=recentPose(obj,seconds)
            first=max(1,obj.PoseCount-ceil(seconds*120));value=obj.PoseData(first:obj.PoseCount,:);
            if ~isempty(value),value=value(value(:,1)>=value(end,1)-seconds,:);end
        end
        function obj=SensorMetrics()
            obj.Calibration=struct('version',1,'gyro_bias_dps',zeros(3,3),'gyro_valid',false(1,3), ...
                'accel_offset_g',zeros(3,3),'accel_scale',ones(3,3),'accel_valid',false(1,3), ...
                'faces',nan(3,6,3),'baseline_mean_uV',nan(1,6),'baseline_sd_uV',nan(1,6), ...
                'reference_uV',nan(1,6),'channel_names',{{'BB','TB','AD','MD','FCR','ECR'}}, ...
                'roles',{{'Sternum','Upper arm','Forearm'}},'body_alignment_valid',false, ...
                'axis_convention','Z up, X forward, Y left; scalar-first quaternions sensor-to-world');
            obj.Calibration.gyro_method=repmat({'unavailable'},1,3);
            % Two causal second-order Butterworth sections; 20--450 Hz.
            [obj.HPB,obj.HPA]=butter(2,20/1000,'high');
            [obj.LPB,obj.LPA]=butter(2,450/1000,'low');
        end
        function ingestIMU(obj,t,x,mask)
            x=reshape(x,6,3)';
            obj.RawRing(end+1,:)=[t double(mask) reshape(x',1,18)];
            obj.RawRing=obj.RawRing(obj.RawRing(:,1)>=t-25,:);
            if ~isfinite(obj.LastIMUTime),dt=NaN;else,dt=t-obj.LastIMUTime;end
            obj.LastIMUTime=t;
            saturated=any(abs(x(:,4:6))>=490,2); % firmware +/-500 deg/s
            if mask~=7||any(~isfinite(x),'all')||any(saturated)||(~isnan(dt)&&(dt<=0||dt>.05))
                obj.invalidatePose('Invalid, clipped or missing IMU frame');
                obj.processCalibration(t);obj.appendPose(t);return;
            end
            for s=1:3
                a=(x(s,1:3)-obj.Calibration.accel_offset_g(s,:)).*obj.Calibration.accel_scale(s,:);
                g=(x(s,4:6)-obj.Calibration.gyro_bias_dps(s,:))*pi/180;
                if isnan(dt)
                    obj.Quaternions(s,:)=SensorMetrics.fromGravity(a);
                else
                    R=SensorMetrics.qMatrix(obj.Quaternions(s,:));
                    % Gravity correction is disabled during strong acceleration.
                    if ~strcmp(obj.ReferenceKind,'wear_preview')&&abs(norm(a)-1)<.15
                        measured=a(:)/norm(a);predicted=R'*[0;0;1];
                        g=g+1.5*cross(measured,predicted)';
                    end
                    dq=SensorMetrics.rotationVector(g*dt);
                    q=SensorMetrics.qMultiply(obj.Quaternions(s,:),dq);
                    obj.Quaternions(s,:)=q/norm(q);
                end
            end
            obj.ElbowDeg=NaN;obj.ElevationDeg=NaN;obj.LateralDeg=NaN;obj.BenchRelativeDeg=NaN;
            obj.PreviewAngles(:)=NaN;
            obj.FixtureAngles(:)=NaN;
            if strcmp(obj.ReferenceKind,'none')
                obj.PoseState='Needs reference / mounting calibration';
                if ~isempty(obj.ReferenceIssue),obj.PoseState=['Needs reference / ' obj.ReferenceIssue];end
            elseif strcmp(obj.ReferenceKind,'wear_preview')&&t-obj.ReferenceTime>20
                obj.invalidatePose('Wear preview expired after 20 s; capture a new preview reference');
            elseif t-obj.ReferenceTime>60
                obj.invalidatePose('Reference older than 60 s; re-reference');
            else
                R1=SensorMetrics.qMatrix(obj.Quaternions(1,:));
                R2=SensorMetrics.qMatrix(obj.Quaternions(2,:));
                R3=SensorMetrics.qMatrix(obj.Quaternions(3,:));
                delta=obj.BenchZero'*(R2'*R3);
                obj.BenchRelativeDeg=acosd(max(-1,min(1,(trace(delta)-1)/2)));
                if strcmp(obj.ReferenceKind,'wear_preview')
                    u=R2*obj.LongAxes(:,2);f=R3*obj.LongAxes(:,3);
                    v=obj.Calibration.sternum_reference_R*(R1'*u);
                    obj.PreviewAngles(1)=acosd(max(-1,min(1,dot(u,f))));
                    obj.PreviewAngles(2)=acosd(max(-1,min(1,-v(3))));
                    if norm(v(1:2))>.15,obj.PreviewAngles(3)=atan2d(obj.Side*v(2),v(1));end
                    obj.PoseState=sprintf('WEAR PREVIEW / no six-face accuracy / %.0f s left',max(0,20-t+obj.ReferenceTime));
                elseif strcmp(obj.ReferenceKind,'fixture')
                    u=R2*obj.LongAxes(:,2);f=R3*obj.LongAxes(:,3);
                    v=obj.Calibration.sternum_reference_R*(R1'*u);
                    obj.FixtureAngles(1)=acosd(max(-1,min(1,dot(u,f))));
                    obj.FixtureAngles(2)=acosd(max(-1,min(1,-v(3))));
                    if norm(v(1:2))>.15,obj.FixtureAngles(3)=atan2d(obj.Side*v(2),v(1));end
                    obj.PoseState=sprintf('FIXTURE TEST / simulated segments / %.0f s left',max(0,60-t+obj.ReferenceTime));
                elseif strcmp(obj.ReferenceKind,'body')&&obj.Calibration.body_alignment_valid
                    u=R2*obj.LongAxes(:,2);f=R3*obj.LongAxes(:,3);
                    v=obj.Calibration.sternum_reference_R*(R1'*u);
                    obj.ElbowDeg=acosd(max(-1,min(1,dot(u,f))));
                    obj.ElevationDeg=acosd(max(-1,min(1,-v(3))));
                    if norm(v(1:2))>.15,obj.LateralDeg=atan2d(obj.Side*v(2),v(1));end
                    obj.PoseState=sprintf('BODY TEST / engineering angles / %.0f s left',max(0,60-t+obj.ReferenceTime));
                else
                    obj.PoseState='Bench reference only; anatomical angles unavailable';
                end
            end
            obj.processCalibration(t);obj.appendPose(t);
        end
        function ingestEMG(obj,t,counts,mode)
            if isempty(t),return;end
            t=t(:);counts=reshape(counts,numel(t),6);
            discontinuity=isfinite(obj.LastEMGTime)&&(t(1)-obj.LastEMGTime>.0015||t(1)<=obj.LastEMGTime);
            obj.LastEMGTime=t(end);
            if mode~=obj.FilterMode||discontinuity
                obj.resetEMGFilters();obj.FilterMode=mode;
            end
            if mode~='E'
                obj.EMGState(:)={'Test mode / not physiological'};obj.Envelope(:)=NaN;obj.Normalized(:)=NaN;return;
            end
            env=nan(size(counts));
            for ch=1:6
                raw=counts(:,ch);
                if any(~isfinite(raw)),obj.rejectEMG(ch,'Not acquired');continue;end
                if any(abs(raw)>=.99*(2^23-1)),obj.rejectEMG(ch,'Clipping / invalid');continue;end
                uV=raw*2.4e6/(6*2^23);
                [y,obj.HPZ(:,ch)]=filter(obj.HPB,obj.HPA,uV,obj.HPZ(:,ch));
                [y,obj.LPZ(:,ch)]=filter(obj.LPB,obj.LPA,y,obj.LPZ(:,ch));
                [r,obj.RMSZ(:,ch)]=filter(ones(100,1)/100,1,y.^2,obj.RMSZ(:,ch));
                obj.Warm(ch)=obj.Warm(ch)+numel(raw);
                % Engineering gross-amplitude guard, not a clinical threshold.
                % Floating leads can be far outside the useful EMG range even
                % before the ADC reaches its rails.
                if obj.Warm(ch)>=1000&&sqrt(max(0,r(end)))>10000
                    obj.rejectEMG(ch,'Excessive input / invalid');continue;
                end
                if obj.Warm(ch)>=1000
                    env(:,ch)=sqrt(max(0,r));obj.EMGState{ch}='Signal ready / calibration needed';
                else,obj.EMGState{ch}='Filter warmup';end
            end
            for k=1:numel(t)
                obj.InputSamples=obj.InputSamples+1;
                if mod(obj.InputSamples,20)~=0,continue;end % 10 ms envelope updates
                obj.Envelope=env(k,:);obj.Normalized(:)=NaN;
                for ch=1:6
                    if ~isfinite(env(k,ch)),continue;end
                    b=obj.Calibration.baseline_mean_uV(ch);sd=obj.Calibration.baseline_sd_uV(ch);ref=obj.Calibration.reference_uV(ch);
                    if isfinite(b)&&isfinite(sd)
                        obj.updateActivation(ch,t(k),env(k,ch),b,max(sd,.25));
                        obj.EMGState{ch}='Baseline calibrated';
                    end
                    if isfinite(ref)&&ref>b
                        obj.Normalized(ch)=max(0,(env(k,ch)-b)/(ref-b));
                        obj.EMGState{ch}='Normalized / reference calibrated';
                    end
                end
                obj.EnvelopeCount=obj.EnvelopeCount+1;
                if obj.EnvelopeCount>size(obj.EnvelopeData,1),obj.EnvelopeData(obj.EnvelopeCount+59999,13)=NaN;end
                obj.EnvelopeData(obj.EnvelopeCount,:)=[t(k) obj.Envelope obj.Normalized];
                obj.processCalibration(t(k));
            end
        end
        function [ok,message]=beginCalibration(obj,kind,sensor,face)
            if nargin<3,sensor=1;end;if nargin<4,face=1;end
            ok=false;
            if ~isempty(obj.Request),message='A calibration is already running.';return;end
            if ~isempty(obj.Trial),message='End the current trial before calibration.';return;end
            if any(strcmp(kind,{'gyro','face','weargyro','wear_reference','body_reference','fixture_reference'}))
                if isempty(obj.RawRing),message='No IMU data.';return;end
                start=obj.RawRing(end,1);duration=5;if strcmp(kind,'face'),duration=2;end
                if strcmp(kind,'weargyro'),duration=10;end
                if any(strcmp(kind,{'wear_reference','body_reference','fixture_reference'}))
                    if any(~obj.Calibration.gyro_valid),message='Load valid gyro parameters or capture a gyro zero first.';return;end
                    if ~strcmp(kind,'wear_reference')&&any(~obj.Calibration.accel_valid)
                        message='Load valid six-face calibration before this test.';return;
                    end
                    if numel(sensor)~=3||any(~ismember(sensor,1:6))||~ismember(face,{'Left','Right'})
                        message='Need three mounting axes and a Left / Right side.';return;
                    end
                    duration=15;
                end
                obj.invalidatePose('Calibration in progress; reference invalidated');
            else
                if isempty(obj.EnvelopeHistory)||~isfinite(obj.Envelope(sensor))
                    message='Need valid external EMG; clipping, missing and test signals are rejected.';return;
                end
                if strcmp(kind,'reference')&&~isfinite(obj.Calibration.baseline_mean_uV(sensor))
                    message='Record a rest baseline first.';return;
                end
                start=obj.EnvelopeHistory(end,1);duration=20;if strcmp(kind,'reference'),duration=3;end
            end
            obj.Request=struct('kind',kind,'sensor',sensor,'face',face,'start',start,'duration',duration);
            obj.CalibrationDiagnostics=struct('kind',kind,'status','recording');
            message=sprintf('Recording %s / %.0f s. Keep the requested condition.',kind,duration);
            obj.CalibrationMessage=message;ok=true;
        end
        function [ok,message]=captureReference(obj,kind,axes,side,confirmed)
            if nargin<3,axes=[1 1 1];end;if nargin<4,side='Right';end;if nargin<5,confirmed=false;end
            ok=false;
            if ~isempty(obj.Trial),message='End the current trial before changing reference.';return;end
            if ~isempty(obj.Request),message='Wait for the current calibration to finish.';return;end
            if isempty(obj.RawRing)||any(~obj.Calibration.gyro_valid)
                message='Capture a valid table gyro zero or Wear zero first.';return;
            end
            if any(strcmp(kind,{'body','wear_preview','fixture'}))
                preview=strcmp(kind,'wear_preview');
                if ~confirmed
                    message='Confirm IMU roles / axes and the straight-forward arm or fixture reference pose.';return;
                end
                if ~preview&&any(~obj.Calibration.accel_valid)
                    message='Body angles require six-face calibration and verified mounting / reference pose.';return;
                end
                recent=obj.RawRing(obj.RawRing(:,1)>=obj.RawRing(end,1)-2,:);
                if size(recent,1)<150||recent(end,1)-recent(1,1)<1.9||any(recent(:,2)~=7)||any(diff(recent(:,1))>.04)
                    message='Need two seconds of continuous valid reference-pose data.';return;
                end
                candidateQ=obj.Quaternions;candidateAxes=obj.LongAxes;
                for s=1:3
                    raw=recent(:,2+(s-1)*6+(1:6));
                    limit=.3;meanLimit=1;spanLimit=Inf;
                    if preview||strcmp(kind,'body')
                        % A supported wearer is not a table. Permit small
                        % cyclic breathing/tremor, while bounding actual
                        % integrated motion during the reference window.
                        limit=2;spanLimit=2;
                        if s==1,limit=3;meanLimit=1.5;spanLimit=3;end
                    end
                    g=raw(:,4:6)-obj.Calibration.gyro_bias_dps(s,:);
                    integrated=cumsum(g.*[0;diff(recent(:,1))],1);
                    span=max(max(integrated,[],1)-min(integrated,[],1));
                    if max(std(g))>limit||max(abs(mean(g)))>meanLimit||span>spanLimit||max(std(raw(:,1:3)))>.04
                        message=sprintf('IMU %d reference moving: gyro SD %.2f/%.2f, residual %.2f/%.2f deg/s; excursion %.2f/%.2f deg; accel SD %.3f/0.040 g.', ...
                            s,max(std(g)),limit,max(abs(mean(g))),meanLimit,span,spanLimit,max(std(raw(:,1:3))));return;
                    end
                    a=(mean(raw(:,1:3))-obj.Calibration.accel_offset_g(s,:)).*obj.Calibration.accel_scale(s,:);
                    if any(~isfinite(a))||norm(a)<.7||norm(a)>1.3
                        message=sprintf('IMU %d reference gravity invalid: %.3f g.',s,norm(a));return;
                    end
                    forward=SensorMetrics.axisVector(axes(s));
                    z=a(:)/norm(a);y=cross(z,forward);
                    minimum=.9;if preview,minimum=.7;end
                    if norm(y)<minimum,message=sprintf('IMU %d: reference axis too close to vertical; extend arm forward and check axis.',s);return;end
                    y=y/norm(y);x=cross(y,z);R=[x';y';z'];
                    candidateQ(s,:)=SensorMetrics.matrixQ(R);candidateAxes(:,s)=forward;
                    % A known straight-forward pose defines a local zero for
                    % preview only. It does not estimate intrinsic accel bias.
                    if preview,candidateAxes(:,s)=x;end
                end
                obj.Quaternions=candidateQ;obj.LongAxes=candidateAxes;
                % R1' alone returns sensor coordinates, not anatomical axes.
                % Preserve the chest sensor-to-neutral-body alignment even
                % when the chest module uses +Z forward instead of +X.
                obj.Calibration.sternum_reference_R=SensorMetrics.qMatrix(candidateQ(1,:));
                obj.Side=-1;if strcmp(side,'Left'),obj.Side=1;end
                obj.Calibration.body_alignment_valid=strcmp(kind,'body');
                if preview
                    message='Wear preview captured / 20 s gyro tracking. Accel remains uncalibrated; trial angle metrics disabled.';
                elseif strcmp(kind,'fixture')
                    message='Fixture reference captured / 60 s. Simulated segments only; participant angle metrics disabled.';
                else
                    message='Engineering reference captured. Recheck using known poses; no clinical accuracy claim.';
                end
            else
                obj.Calibration.body_alignment_valid=false;
                message='Bench reference captured. Anatomical angles remain unavailable.';
            end
            R2=SensorMetrics.qMatrix(obj.Quaternions(2,:));R3=SensorMetrics.qMatrix(obj.Quaternions(3,:));
            obj.BenchZero=R2'*R3;obj.ReferenceKind=kind;obj.ReferenceTime=obj.LastIMUTime;obj.ReferenceIssue='';ok=true;
            obj.CalibrationMessage=message;
        end
        function cancelPoseReference(obj,reason)
            if ~isempty(obj.Request)&&any(strcmp(obj.Request.kind,{'wear_reference','body_reference','fixture_reference'}))
                obj.Request=[];obj.CalibrationMessage=reason;
                obj.CalibrationDiagnostics=struct('kind','reference','status','cancelled','message',reason);
            end
            obj.invalidatePose(reason);
        end
        function invalidatePose(obj,reason)
            obj.ReferenceKind='none';obj.ReferenceTime=NaN;obj.Calibration.body_alignment_valid=false;
            obj.ReferenceIssue=reason;
            obj.ElbowDeg=NaN;obj.ElevationDeg=NaN;obj.LateralDeg=NaN;obj.BenchRelativeDeg=NaN;
            obj.PreviewAngles(:)=NaN;
            obj.FixtureAngles(:)=NaN;
            obj.PoseState=reason;
        end
        function resetTracking(obj,reason)
            obj.invalidatePose(reason);obj.LastIMUTime=NaN;obj.LastEMGTime=NaN;obj.RawRing=zeros(0,20);
            obj.Request=[];obj.resetEMGFilters();
        end
        function event(obj,kind,time,hostTime)
            if nargin<4,hostTime=NaN;end
            obj.Events(end+1)=struct('time_s',time,'host_s',hostTime,'kind',kind, ...
                'source','UI software marker; timing latency unvalidated','candidate_s',NaN,'confirmation_s',NaN);
            switch kind
                case {'Start A','Start B'}
                    if ~isempty(obj.Trial),error('End the current trial first.');end
                    obj.Trial=struct('type',kind(end),'start',time,'go',NaN,'hold',NaN,'return',NaN,'relax',NaN, ...
                        'onset_ms',NaN,'release_ms',NaN,'onset_reason','No valid onset','release_reason','No valid release', ...
                        'go_armed',false,'relax_armed',false);obj.Phase='REST';
                case 'Go'
                    if isempty(obj.Trial),return;end
                    obj.Trial.go=time;obj.Phase='OUTWARD';
                    b=obj.Calibration.baseline_mean_uV(1);sd=obj.Calibration.baseline_sd_uV(1);
                    obj.Trial.go_armed=~obj.Active(1)&&isnan(obj.EnterTime(1))&&isfinite(obj.Envelope(1)) ...
                        &&isfinite(b)&&obj.Envelope(1)<b+3*max(sd,.25);
                    if ~obj.Trial.go_armed,obj.Trial.onset_reason='Pre-activated or EMG not calibrated / valid';end
                case 'Hold'
                    if isempty(obj.Trial),return;end
                    obj.Trial.hold=time;obj.Phase='HOLD';
                case 'Return'
                    if isempty(obj.Trial),return;end
                    obj.Trial.return=time;obj.Phase='RETURN';
                case 'Relax'
                    if isempty(obj.Trial),return;end
                    obj.Trial.relax=time;obj.Phase='REST';
                    obj.Trial.relax_armed=obj.Active(1)&&isnan(obj.ExitTime(1))&&isfinite(obj.Envelope(1));
                    if ~obj.Trial.relax_armed,obj.Trial.release_reason='Already relaxed or EMG invalid';end
                case 'End'
                    obj.endTrial(time);
            end
        end
        function s=getStatus(obj)
            s=struct('pose_state',obj.PoseState,'gyro_calibrated',obj.Calibration.gyro_valid, ...
                'accelerometer_calibrated',obj.Calibration.accel_valid,'body_alignment_valid',obj.Calibration.body_alignment_valid, ...
                'reference_kind',obj.ReferenceKind,'elbow_deg',obj.ElbowDeg,'elevation_deg',obj.ElevationDeg, ...
                'lateral_plane_deg',obj.LateralDeg,'bench_relative_rotation_deg',obj.BenchRelativeDeg, ...
                'envelope_uV',obj.Envelope,'normalized',obj.Normalized,'emg_state',{obj.EMGState}, ...
                'phase',obj.Phase,'calibration_message',obj.CalibrationMessage,'last_trial',obj.LastTrial);
            s.preview_angles_deg=obj.PreviewAngles;
            s.preview_only=strcmp(obj.ReferenceKind,'wear_preview');
            s.fixture_only=strcmp(obj.ReferenceKind,'fixture');s.fixture_angles_deg=obj.FixtureAngles;
            s.calibration_pending=~isempty(obj.Request);s.reference_issue=obj.ReferenceIssue;
            s.reference_remaining_s=NaN;
            if ~strcmp(obj.ReferenceKind,'none')
                duration=60;if strcmp(obj.ReferenceKind,'wear_preview'),duration=20;end
                s.reference_remaining_s=max(0,duration-obj.LastIMUTime+obj.ReferenceTime);
            end
            s.calibration_diagnostics=obj.CalibrationDiagnostics;
            s.gyro_bias_dps=obj.Calibration.gyro_bias_dps;
            s.corrected_gyro_dps=nan(3,3);s.corrected_accel_g=nan(3,3);
            if ~isempty(obj.RawRing)
                row=obj.RawRing(end,:);
                for sensor=1:3
                    if bitget(uint8(row(2)),sensor)
                        x=row(2+(sensor-1)*6+(1:6));
                        s.corrected_gyro_dps(sensor,:)=x(4:6)-obj.Calibration.gyro_bias_dps(sensor,:);
                        s.corrected_accel_g(sensor,:)=(x(1:3)-obj.Calibration.accel_offset_g(sensor,:)).*obj.Calibration.accel_scale(sensor,:);
                    end
                end
            end
        end
        function saveCalibration(obj,path)
            calibration=obj.Calibration;
            calibration.saved_at=char(datetime('now','Format','yyyy-MM-dd HH:mm:ss'));
            calibration.note='IMU order must match. Body reference is intentionally not restored after a restart.';
            fid=fopen(path,'w');if fid<0,error('Cannot write calibration');end
            c=onCleanup(@()fclose(fid));fwrite(fid,jsonencode(calibration,'PrettyPrint',true),'char');
        end
        function loadCalibration(obj,path)
            c=jsondecode(fileread(path));
            if ~isfield(c,'version')||c.version~=1||~isequal(size(c.gyro_bias_dps),[3 3]) ...
                    ||~isequal(size(c.accel_scale),[3 3])||any(~isfinite(c.gyro_bias_dps),'all') ...
                    ||any(~isfinite(c.accel_scale),'all')||any(c.accel_scale(:)<=0)
                error('Invalid calibration file');
            end
            c.gyro_valid=reshape(logical(c.gyro_valid),1,3);c.accel_valid=reshape(logical(c.accel_valid),1,3);
            if ~isfield(c,'gyro_method'),c.gyro_method=repmat({'legacy calibration'},1,3);end
            % Saved parameters cannot authorize a previous body alignment.
            c.body_alignment_valid=false;
            for name={'baseline_mean_uV','baseline_sd_uV','reference_uV'}
                c.(name{1})=reshape(c.(name{1}),1,6);
            end
            obj.Calibration=c;obj.resetTracking('Calibration loaded; capture a new reference');
            obj.CalibrationMessage=sprintf('Loaded gyro %d/3, accel %d/3. Capture a new reference.',sum(c.gyro_valid),sum(c.accel_valid));
            obj.CalibrationDiagnostics=struct('kind','load','status','loaded','source',char(path));
        end
        function export(obj,folder,timeRange,imuOnly)
            if nargin<3,timeRange=[-Inf Inf];end
            if nargin<4,imuOnly=false;end
            if ~exist(folder,'dir'),mkdir(folder);end
            pnames={'time_s','q1_w','q1_x','q1_y','q1_z','q2_w','q2_x','q2_y','q2_z', ...
                'q3_w','q3_x','q3_y','q3_z','elbow_deg','elevation_deg','lateral_plane_deg','bench_relative_deg','body_valid', ...
                'preview_elbow_deg','preview_elevation_deg','preview_lateral_plane_deg', ...
                'fixture_elbow_deg','fixture_elevation_deg','fixture_lateral_plane_deg'};
            p=obj.PoseHistory;
            p=p(p(:,1)>=timeRange(1)&p(:,1)<=timeRange(2),:);
            if size(p,2)<24,p(:,end+1:24)=NaN;end % preserve older recorded sessions
            writetable(array2table(p,'VariableNames',pnames),fullfile(folder,'pose_metrics.csv'));
            if ~imuOnly
                names={'time_s'};for ch=1:6,names{end+1}=sprintf('ch%d_rms_uV',ch);end
                for ch=1:6,names{end+1}=sprintf('ch%d_normalized',ch);end
                writetable(array2table(obj.EnvelopeHistory,'VariableNames',names),fullfile(folder,'emg_envelope.csv'));
                fid=fopen(fullfile(folder,'events.json'),'w');fwrite(fid,jsonencode(obj.Events,'PrettyPrint',true),'char');fclose(fid);
                fid=fopen(fullfile(folder,'trials.json'),'w');fwrite(fid,jsonencode(obj.Trials,'PrettyPrint',true),'char');fclose(fid);
            end
            obj.saveCalibration(fullfile(folder,'calibration.json'));
            fid=fopen(fullfile(folder,'metric_status.json'),'w');fwrite(fid,jsonencode(obj.getStatus(),'PrettyPrint',true),'char');fclose(fid);
        end
    end
    methods (Access=private)
        function processCalibration(obj,t)
            r=obj.Request;if isempty(r),return;end
            if any(strcmp(r.kind,{'wear_reference','body_reference','fixture_reference'}))
                % Arm the check first, then wait for NEW steady reference
                % data. Only the IMU stream may trigger this pose capture.
                if abs(t-obj.LastIMUTime)>1e-6||t-r.start<2.1,return;end
                obj.Request=[];
                target='wear_preview';
                if strcmp(r.kind,'body_reference'),target='body';elseif strcmp(r.kind,'fixture_reference'),target='fixture';end
                [accepted,message]=obj.captureReference(target,r.sensor,r.face,true);
                if accepted
                    obj.CalibrationDiagnostics=struct('kind',r.kind,'status','captured', ...
                        'time_s',t,'message',message,'mounting_axes',r.sensor,'side',r.face);
                elseif t-r.start>=r.duration
                    obj.CalibrationMessage=['No steady forward reference captured: ' message];
                    obj.CalibrationDiagnostics=struct('kind',r.kind,'status','rejected','message',message);
                else
                    obj.Request=r;
                    obj.CalibrationMessage=sprintf('Waiting for steady forward pose / %.0f s left. %s',r.duration-t+r.start,message);
                end
                return;
            end
            if t-r.start<r.duration,return;end
            % IMU and ADC use one clock. Only process a request from its own
            % sample stream once its required buffer duration is available.
            if any(strcmp(r.kind,{'gyro','face','weargyro'}))
                rows=obj.RawRing(obj.RawRing(:,1)>=r.start&obj.RawRing(:,1)<=r.start+r.duration,:);
                if isempty(rows)||rows(end,1)<r.start+r.duration-.04,return;end
                obj.Request=[];
                if rows(end,1)-rows(1,1)<r.duration-.05||any(rows(:,2)~=7)||any(diff(rows(:,1))>.04)||any(~isfinite(rows),'all')
                    obj.CalibrationMessage='Calibration rejected: missing IMU data.';return;
                end
                if strcmp(r.kind,'weargyro')
                    [accepted,bias,detail]=SensorMetrics.wearableZero(rows);
                    obj.CalibrationDiagnostics=detail;
                    if ~accepted,obj.CalibrationMessage=detail.message;return;end
                    obj.Calibration.gyro_bias_dps=bias;obj.Calibration.gyro_valid(:)=true;
                    obj.Calibration.gyro_method(:)={'wear / two quiet 3 s windows / provisional'};
                    obj.invalidatePose('Wear zero updated; capture a new reference');
                    obj.CalibrationMessage='Wear gyro zero captured for all three IMUs; six-face status unchanged.';
                elseif strcmp(r.kind,'gyro')
                    for s=1:3
                        x=rows(:,2+(s-1)*6+(1:6));
                        if max(std(x(:,4:6)))>.25||max(abs(mean(x(:,4:6))))>20||max(std(x(:,1:3)))>.01||norm(mean(x(:,1:3)))<.7||norm(mean(x(:,1:3)))>1.3
                            obj.CalibrationMessage=sprintf('IMU %d gyro zero rejected: gyro SD %.2f/0.25, mean %.2f/20 deg/s; accel SD %.3f/0.010, norm %.3f/0.7-1.3 g.', ...
                                s,max(std(x(:,4:6))),max(abs(mean(x(:,4:6)))),max(std(x(:,1:3))),norm(mean(x(:,1:3))));return;
                        end
                    end
                    for s=1:3,obj.Calibration.gyro_bias_dps(s,:)=mean(rows(:,2+(s-1)*6+(4:6)));end
                    obj.Calibration.gyro_valid(:)=true;obj.invalidatePose('Gyro zero updated; capture reference');
                    obj.Calibration.gyro_method(:)={'table / 5 s'};
                    obj.CalibrationMessage='Gyro zero captured for all three IMUs.';
                else
                    x=rows(:,2+(r.sensor-1)*6+(1:3));axis=ceil(r.face/2);sgn=1-2*mod(r.face+1,2);
                    avg=mean(x);other=setdiff(1:3,axis);
                    if max(std(x))>.01||sgn*avg(axis)<.65||sgn*avg(axis)>1.35||max(abs(avg(other)))>.3
                        obj.CalibrationMessage='Face rejected: wrong orientation or movement.';return;
                    end
                    obj.Calibration.faces(r.sensor,r.face,:)=avg;
                    faces=squeeze(obj.Calibration.faces(r.sensor,:,:));
                    if all(isfinite(faces),'all')
                        offset=zeros(1,3);scale=zeros(1,3);
                        for a=1:3,offset(a)=(faces(2*a-1,a)+faces(2*a,a))/2;scale(a)=2/(faces(2*a-1,a)-faces(2*a,a));end
                        corrected=(faces-offset).*scale;ideal=[1 0 0;-1 0 0;0 1 0;0 -1 0;0 0 1;0 0 -1];
                        if any(scale<.5)||any(scale>1.5)||max(abs(corrected-ideal),[],'all')>.12
                            obj.Calibration.accel_valid(r.sensor)=false;
                            obj.CalibrationMessage='Six-face fit rejected: repeat misaligned faces.';return;
                        end
                        obj.Calibration.accel_offset_g(r.sensor,:)=offset;obj.Calibration.accel_scale(r.sensor,:)=scale;
                        obj.Calibration.accel_valid(r.sensor)=true;obj.invalidatePose('Acceleration calibration updated');
                    end
                    obj.CalibrationMessage=sprintf('IMU %d: %d/6 faces captured.',r.sensor,sum(all(isfinite(faces),2)));
                end
            else
                rows=obj.EnvelopeData(1:obj.EnvelopeCount,:);
                rows=rows(rows(:,1)>=r.start&rows(:,1)<=r.start+r.duration,:);
                if isempty(rows)||rows(end,1)<r.start+r.duration-.03,return;end
                obj.Request=[];x=rows(:,1+r.sensor);
                if any(~isfinite(x))||numel(x)<r.duration*90
                    obj.CalibrationMessage='EMG calibration rejected: clipping, gaps or invalid data.';return;
                end
                if strcmp(r.kind,'baseline')
                    if mean(x)<.05,obj.CalibrationMessage='Baseline rejected: flat / disconnected input.';return;end
                    obj.Calibration.baseline_mean_uV(r.sensor)=mean(x);obj.Calibration.baseline_sd_uV(r.sensor)=std(x);
                    obj.Calibration.reference_uV(r.sensor)=NaN;
                    obj.CalibrationMessage='Rest baseline captured. Record a comfortable reference activation.';
                else
                    value=median(x);b=obj.Calibration.baseline_mean_uV(r.sensor);sd=obj.Calibration.baseline_sd_uV(r.sensor);
                    if value<=max(2*b,b+5*max(sd,.25))
                        obj.CalibrationMessage='Reference rejected: activation too close to baseline.';return;
                    end
                    obj.Calibration.reference_uV(r.sensor)=value;obj.CalibrationMessage='Reference captured; normalization enabled.';
                end
            end
        end
        function appendPose(obj,t)
            if size(obj.PoseData,2)<24,obj.PoseData(:,end+1:24)=NaN;end
            obj.PoseCount=obj.PoseCount+1;
            if obj.PoseCount>size(obj.PoseData,1),obj.PoseData(obj.PoseCount+59999,24)=NaN;end
            obj.PoseData(obj.PoseCount,:)=[t reshape(obj.Quaternions',1,12) obj.ElbowDeg obj.ElevationDeg obj.LateralDeg ...
                obj.BenchRelativeDeg double(obj.Calibration.body_alignment_valid&&isfinite(obj.ElbowDeg)) obj.PreviewAngles obj.FixtureAngles];
        end
        function rejectEMG(obj,ch,reason)
            obj.HPZ(:,ch)=0;obj.LPZ(:,ch)=0;obj.RMSZ(:,ch)=0;obj.Warm(ch)=0;
            obj.Envelope(ch)=NaN;obj.Normalized(ch)=NaN;obj.EMGState{ch}=reason;
            obj.Active(ch)=false;obj.EnterTime(ch)=NaN;obj.ExitTime(ch)=NaN;
            if ch==1&&~isempty(obj.Trial)
                obj.Trial.go_armed=false;obj.Trial.relax_armed=false;
                obj.Trial.onset_ms=NaN;obj.Trial.release_ms=NaN;
                obj.Trial.onset_reason='EMG became invalid';obj.Trial.release_reason='EMG became invalid';
            end
        end
        function resetEMGFilters(obj)
            for ch=1:6,obj.rejectEMG(ch,'Warmup / discontinuity');end
            obj.InputSamples=0;
        end
        function updateActivation(obj,ch,t,value,b,sd)
            if ~obj.Active(ch)
                if value>b+3*sd
                    if isnan(obj.EnterTime(ch)),obj.EnterTime(ch)=t;end
                    if t-obj.EnterTime(ch)>=.1
                        candidate=obj.EnterTime(ch);obj.Active(ch)=true;obj.ExitTime(ch)=NaN;
                        obj.addDetection('onset',ch,candidate,t);
                    end
                else,obj.EnterTime(ch)=NaN;end
            else
                if value<b+2*sd
                    if isnan(obj.ExitTime(ch)),obj.ExitTime(ch)=t;end
                    if t-obj.ExitTime(ch)>=.1
                        candidate=obj.ExitTime(ch);obj.Active(ch)=false;obj.EnterTime(ch)=NaN;
                        obj.addDetection('release',ch,candidate,t);
                    end
                else,obj.ExitTime(ch)=NaN;end
            end
        end
        function addDetection(obj,kind,ch,candidate,confirmation)
            obj.Events(end+1)=struct('time_s',candidate,'host_s',NaN,'kind',sprintf('CH%d_%s',ch,kind), ...
                'source','Causal 20-450 Hz + 50 ms trailing RMS + 100 ms dwell', ...
                'candidate_s',candidate,'confirmation_s',confirmation);
            if ch~=1||isempty(obj.Trial),return;end
            if strcmp(kind,'onset')&&obj.Trial.go_armed&&candidate>=obj.Trial.go&&isnan(obj.Trial.onset_ms)
                if candidate-obj.Trial.go<=5,obj.Trial.onset_ms=(candidate-obj.Trial.go)*1000;obj.Trial.onset_reason='Provisional software-cue timing';end
            elseif strcmp(kind,'release')&&obj.Trial.relax_armed&&candidate>=obj.Trial.relax&&isnan(obj.Trial.release_ms)
                if candidate-obj.Trial.relax<=5,obj.Trial.release_ms=(candidate-obj.Trial.relax)*1000;obj.Trial.release_reason='Provisional software-cue timing';end
            end
        end
        function endTrial(obj,t)
            if isempty(obj.Trial),return;end
            tr=obj.Trial;tr.end=t;tr.elbow_rom_deg=NaN;tr.hold_sd_deg=NaN;tr.bb_tb_cci=NaN;tr.ad_md_ratio=NaN;
            tr.fcr_ecr_cci=NaN;tr.ad_md_onset_difference_ms=NaN;
            tr.channel_mean_normalized=nan(1,6);tr.channel_integral_normalized_s=nan(1,6);
            tr.cue_to_hold_s=NaN;
            tr.validity='Unavailable values are NaN; manual stage tags, no clinical label.';
            if isfinite(tr.go)&&isfinite(tr.hold)&&tr.hold>tr.go
                tr.cue_to_hold_s=tr.hold-tr.go;
                p=obj.PoseHistory(obj.PoseHistory(:,1)>=tr.go&obj.PoseHistory(:,1)<=tr.hold,:);
                if size(p,1)>1&&p(1,1)<=tr.go+.03&&p(end,1)>=tr.hold-.03&&max(diff(p(:,1)))<.04 ...
                        &&all(isfinite(p(:,14)))&&all(p(:,18)==1),tr.elbow_rom_deg=max(p(:,14))-min(p(:,14));end
                e=obj.EnvelopeHistory(obj.EnvelopeHistory(:,1)>=tr.go&obj.EnvelopeHistory(:,1)<=tr.hold,:);
                if size(e,1)<2||e(1,1)>tr.go+.03||e(end,1)<tr.hold-.03||max(diff(e(:,1)))>.03,e=zeros(0,13);end
                for ch=1:6
                    if size(e,1)>1&&all(isfinite(e(:,7+ch)))
                        tr.channel_mean_normalized(ch)=mean(e(:,7+ch));
                        tr.channel_integral_normalized_s(ch)=trapz(e(:,1),e(:,7+ch));
                    end
                end
                if size(e,1)>1&&all(isfinite(e(:,[8 9])),'all'),tr.bb_tb_cci=mean(min(e(:,8),e(:,9)));end
                if size(e,1)>1&&all(isfinite(e(:,[12 13])),'all'),tr.fcr_ecr_cci=mean(min(e(:,12),e(:,13)));end
                if size(e,1)>1&&all(isfinite(e(:,[10 11])),'all')
                    a=mean(e(:,10));m=mean(e(:,11));if a+m>.1,tr.ad_md_ratio=m/(a+m);end
                end
                a=obj.Events(strcmp({obj.Events.kind},'CH3_onset')&[obj.Events.time_s]>=tr.go&[obj.Events.time_s]<=tr.hold);
                m=obj.Events(strcmp({obj.Events.kind},'CH4_onset')&[obj.Events.time_s]>=tr.go&[obj.Events.time_s]<=tr.hold);
                if ~isempty(a)&&~isempty(m),tr.ad_md_onset_difference_ms=(m(1).time_s-a(1).time_s)*1000;end
            end
            if isfinite(tr.hold)&&isfinite(tr.return)&&tr.return-tr.hold>=1
                p=obj.PoseHistory(obj.PoseHistory(:,1)>=tr.hold&obj.PoseHistory(:,1)<=tr.return,:);
                if size(p,1)>1&&p(end,1)-p(1,1)>=1&&all(p(:,18)==1)&&all(isfinite(p(:,14)))&&max(diff(p(:,1)))<.04
                    tr.hold_sd_deg=std(p(:,14));
                end
            end
            obj.LastTrial=tr;if isempty(obj.Trials),obj.Trials=tr;else,obj.Trials(end+1)=tr;end
            obj.Trial=[];obj.Phase='REST';
        end
    end
    methods (Static)
        function [ok,bias,detail]=wearableZero(rows)
            % Engineering rest detector for a supported, stationary wearer.
            % Constant yaw cannot be distinguished from bias by a six-axis
            % IMU alone. The user must remain still; this is not a calibration
            % of accelerometer bias, gain, gyro scale, or absolute heading.
            ok=false;bias=nan(3,3);
            detail=struct('kind','weargyro','status','rejected','message','Wear zero rejected: need 10 s of complete IMU data.');
            if size(rows,1)<900||any(~isfinite(rows),'all')||any(rows(:,2)~=7) ...
                    ||rows(end,1)-rows(1,1)<9.8||any(diff(rows(:,1))<=0)||any(diff(rows(:,1))>.04),return;end
            windows=struct('start',{},'indices',{},'mean_a',{},'mean_g',{},'stats',{},'score',{});
            for start=rows(1,1)+.8:.5:rows(end,1)-3
                ids=find(rows(:,1)>=start&rows(:,1)<=start+3);
                if numel(ids)<285||rows(ids(end),1)-rows(ids(1),1)<2.95,continue;end
                stats=zeros(3,5);ma=zeros(3,3);mg=zeros(3,3);
                for sensor=1:3
                    x=rows(ids,2+(sensor-1)*6+(1:6));
                    ma(sensor,:)=mean(x(:,1:3));mg(sensor,:)=mean(x(:,4:6));
                    half=floor(size(x,1)/2);
                    stats(sensor,:)=[max(std(x(:,4:6))),max(std(x(:,1:3))),norm(ma(sensor,:)), ...
                        max(abs(mean(x(1:half,1:3))-mean(x(half+1:end,1:3)))),max(abs(mg(sensor,:)))];
                end
                score=max([stats(:,1)/.8;stats(:,2)/.03;.7./stats(:,3);stats(:,3)/1.3;stats(:,4)/.025;stats(:,5)/20]);
                windows(end+1)=struct('start',start,'indices',ids,'mean_a',ma,'mean_g',mg,'stats',stats,'score',score); %#ok<AGROW>
            end
            if isempty(windows),return;end
            [~,best]=min([windows.score]);w=windows(best);
            detail.best_window_start_s=w.start;detail.best_window_stats=w.stats;
            detail.stats_columns={'gyro_sd_dps','accel_sd_g','mean_accel_norm_g','half_window_accel_drift_g','max_mean_gyro_dps'};
            for sensor=1:3
                v=w.stats(sensor,:);
                if v(1)>.8||v(2)>.03||v(3)<.7||v(3)>1.3||v(4)>.025||v(5)>20
                    detail.message=sprintf('IMU %d wear zero rejected: gyro SD %.2f/0.80 deg/s; accel SD %.3f/0.030 g; gravity %.3f g; drift %.3f/0.025 g.', ...
                        sensor,v(1),v(2),v(3),v(4));break;
                end
            end
            bestScore=Inf;pair=[];
            for first=1:numel(windows)
                if windows(first).score>1,continue;end
                for second=first+1:numel(windows)
                    if windows(second).score>1||windows(second).start-windows(first).start<3,continue;end
                    gdiff=max(abs(windows(first).mean_g-windows(second).mean_g),[],'all');
                    adiff=max(abs(windows(first).mean_a-windows(second).mean_a),[],'all');
                    score=max([windows(first).score windows(second).score gdiff/.35 adiff/.04]);
                    if score<=1&&score<bestScore,bestScore=score;pair=[first second];end
                end
            end
            if isempty(pair)
                if w.score<=1,detail.message='Wear zero rejected: need two agreeing quiet 3 s windows. Support the arm and keep still.';end
                return;
            end
            chosen=unique([windows(pair(1)).indices;windows(pair(2)).indices]);
            for sensor=1:3,bias(sensor,:)=median(rows(chosen,2+(sensor-1)*6+(4:6)));end
            detail.status='captured';detail.message='Two agreeing quiet windows captured; wearer stationary assumption required.';
            detail.selected_window_start_s=[windows(pair).start];detail.selected_sample_count=numel(chosen);
            detail.gyro_bias_dps=bias;detail.limits=struct('gyro_sd_dps',.8,'accel_sd_g',.03, ...
                'half_window_accel_drift_g',.025,'between_window_gyro_dps',.35,'between_window_accel_g',.04);
            ok=true;
        end
        function q=qMultiply(a,b)
            q=[a(1)*b(1)-dot(a(2:4),b(2:4)), a(1)*b(2:4)+b(1)*a(2:4)+cross(a(2:4),b(2:4))];
        end
        function q=rotationVector(v)
            angle=norm(v);if angle<1e-12,q=[1 0 0 0];else,q=[cos(angle/2) sin(angle/2)*v/angle];end
        end
        function R=qMatrix(q)
            q=q/norm(q);w=q(1);x=q(2);y=q(3);z=q(4);
            R=[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w); ...
                2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w); ...
                2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)];
        end
        function q=matrixQ(R)
            % Stable scalar-first conversion, including 180-degree rotations.
            K=[R(1,1)-R(2,2)-R(3,3),R(1,2)+R(2,1),R(1,3)+R(3,1),R(3,2)-R(2,3); ...
                R(1,2)+R(2,1),R(2,2)-R(1,1)-R(3,3),R(2,3)+R(3,2),R(1,3)-R(3,1); ...
                R(1,3)+R(3,1),R(2,3)+R(3,2),R(3,3)-R(1,1)-R(2,2),R(2,1)-R(1,2); ...
                R(3,2)-R(2,3),R(1,3)-R(3,1),R(2,1)-R(1,2),trace(R)]/3;
            [V,D]=eig(K);[~,k]=max(diag(D));v=V(:,k);q=[v(4) v(1:3)'];if q(1)<0,q=-q;end
        end
        function q=fromGravity(a)
            if any(~isfinite(a))||norm(a)<.1,q=[1 0 0 0];return;end
            a=a(:)/norm(a);z=[0;0;1];axis=cross(a,z);c=dot(a,z);
            if c<-.999999,q=[0 1 0 0];else,q=[1+c axis'];q=q/norm(q);end
        end
        function v=axisVector(index)
            v=zeros(3,1);v(ceil(index/2))=1-2*mod(index+1,2);
        end
    end
end
