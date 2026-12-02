classdef MetricsPanel < handle
    properties (Access=private)
        App
        Engine
        State
        Values
        Titles
        CalibrationStatus
        EMGTable
        SensorMenu
        FaceMenu
        ChannelMenu
        AxisMenus
        SideMenu
        MountCheck
        TrialType
        Cue
        Result
        AngleAxes
        AngleLines
    end
    methods
        function view=MetricsPanel(parent,app,engine)
            view.App=app;view.Engine=engine;bg=[.96 .97 .98];ink=[.13 .18 .25];
            root=uigridlayout(parent,[10 1]);root.Padding=[18 12 18 12];root.RowSpacing=9;
            root.BackgroundColor=bg;root.RowHeight={26,66,36,34,62,44,46,175,'1x',50};
            view.State=uilabel(root,'Text','Needs calibration','FontSize',15,'FontWeight','bold','FontColor',ink);
            cards=uigridlayout(root,[1 4]);cards.ColumnWidth={'1x','1x','1x','1x'};cards.Padding=[0 0 0 0];cards.BackgroundColor=bg;
            titles={'Elbow flexion / deg','Upper-arm elevation / deg','Lateral plane / deg','Bench relative rotation / deg'};
            view.Values=gobjects(1,4);
            view.Titles=gobjects(1,4);
            for k=1:4
                p=uipanel(cards,'BackgroundColor',[1 1 1]);g=uigridlayout(p,[2 1]);g.RowHeight={20,'1x'};g.Padding=[9 3 9 3];g.RowSpacing=0;
                view.Titles(k)=uilabel(g,'Text',titles{k},'FontColor',[.4 .45 .5],'FontSize',11);
                view.Values(k)=uilabel(g,'Text','--','FontSize',23,'FontWeight','bold','FontColor',ink);
            end
            cal=uigridlayout(root,[1 9]);cal.Padding=[0 0 0 0];cal.ColumnWidth={160,78,78,140,'1x',105,105,80,80};cal.BackgroundColor=bg;
            uibutton(cal,'Text','Gyro zero / 5 s','ButtonPushedFcn',@(~,~)view.calibrate('gyro'));
            view.SensorMenu=uidropdown(cal,'Items',{'IMU 1','IMU 2','IMU 3'},'ItemsData',[1 2 3]);
            view.FaceMenu=uidropdown(cal,'Items',{'+X up','-X up','+Y up','-Y up','+Z up','-Z up'},'ItemsData',1:6);
            uibutton(cal,'Text','Capture face / 2 s','ButtonPushedFcn',@(~,~)view.calibrate('face'));
            view.CalibrationStatus=uilabel(cal,'Text','Gyro 0/3 | Accel 0/3','FontSize',11);
            uibutton(cal,'Text','Bench reference','ButtonPushedFcn',@(~,~)view.reference('bench'));
            uibutton(cal,'Text','Body reference','ButtonPushedFcn',@(~,~)view.reference('body'));
            uibutton(cal,'Text','Save cal','ButtonPushedFcn',@(~,~)view.save());
            uibutton(cal,'Text','Load cal','ButtonPushedFcn',@(~,~)view.load());
            wear=uigridlayout(root,[1 4]);wear.Padding=[0 0 0 0];wear.ColumnWidth={160,185,140,'1x'};wear.BackgroundColor=bg;
            uibutton(wear,'Text','Wear zero / 10 s','ButtonPushedFcn',@(~,~)view.calibrate('weargyro'), ...
                'Tooltip','Keep sensors attached. Support the arm and stay still. Selects two agreeing quiet 3 s windows.');
            uibutton(wear,'Text','Wear preview reference','ButtonPushedFcn',@(~,~)view.reference('wear_preview'), ...
                'Tooltip','Waits up to 15 s for a steady forward pose. Normal breathing allowed within bounded motion. 20 s preview; six-face status unchanged.');
            uibutton(wear,'Text','Fixture reference','ButtonPushedFcn',@(~,~)view.reference('fixture'), ...
                'Tooltip','Calibrated IMUs on a bench simulate three segments. 60 s fixture-only angles; no participant angle metrics.');
            uilabel(wear,'Text','Wear preview: 20 s. Fixture test: 60 s, simulated segments only. Confirm roles and axes before reference.', ...
                'FontSize',11,'WordWrap','on');
            mount=uigridlayout(root,[2 8]);mount.Padding=[0 0 0 0];mount.RowHeight={22,30};mount.BackgroundColor=bg;
            mount.ColumnWidth={115,100,115,100,115,100,100,'1x'};
            view.AxisMenus=gobjects(1,3);
            uilabel(mount,'Text','Sternum forward');view.AxisMenus(1)=uidropdown(mount,'Items',{'+X','-X','+Y','-Y','+Z','-Z'},'ItemsData',1:6,'Value',5);
            uilabel(mount,'Text','Upper arm distal');view.AxisMenus(2)=uidropdown(mount,'Items',{'+X','-X','+Y','-Y','+Z','-Z'},'ItemsData',1:6,'Value',1);
            uilabel(mount,'Text','Forearm distal');view.AxisMenus(3)=uidropdown(mount,'Items',{'+X','-X','+Y','-Y','+Z','-Z'},'ItemsData',1:6,'Value',1);
            view.SideMenu=uidropdown(mount,'Items',{'Right','Left'});uilabel(mount,'Text','');
            view.MountCheck=uicheckbox(mount,'Text','IMU 1 sternum / 2 upper arm / 3 forearm; roles and axes checked; arm OR fixture straight forward','Value',false);
            view.MountCheck.Layout.Column=[1 8];view.MountCheck.Layout.Row=2;
            emg=uigridlayout(root,[1 5]);emg.Padding=[0 0 0 0];emg.ColumnWidth={120,155,180,'1x',330};emg.BackgroundColor=bg;
            view.ChannelMenu=uidropdown(emg,'Items',{'CH1 / BB','CH2 / TB','CH3 / AD','CH4 / MD','CH5 / FCR','CH6 / ECR'},'ItemsData',1:6);
            uibutton(emg,'Text','Rest baseline / 20 s','ButtonPushedFcn',@(~,~)view.calibrate('baseline'));
            uibutton(emg,'Text','Reference activation / 3 s','ButtonPushedFcn',@(~,~)view.calibrate('reference'));
            uilabel(emg,'Text','');uilabel(emg,'Text','Causal 20-450 Hz | 50 ms RMS | 10 ms updates','FontSize',11);
            trial=uigridlayout(root,[1 9]);trial.Padding=[0 0 0 0];trial.ColumnWidth={110,100,95,95,95,95,95,'1x',180};trial.BackgroundColor=bg;
            view.TrialType=uidropdown(trial,'Items',{'A / BB timing','B / reach + hold'},'ItemsData',{'A','B'});
            uibutton(trial,'Text','Start trial','ButtonPushedFcn',@(~,~)view.marker(['Start ' view.TrialType.Value]));
            for name={'Go','Hold','Return','Relax','End'}
                value=name{1};uibutton(trial,'Text',value,'ButtonPushedFcn',@(~,~)view.marker(value));
            end
            uilabel(trial,'Text','');view.Cue=uilabel(trial,'Text','REST','FontSize',22,'FontWeight','bold','HorizontalAlignment','center');
            view.EMGTable=uitable(root,'ColumnName',{'Channel','RMS / uV','Normalized','Validity'}, ...
                'ColumnWidth',{95,110,110,'auto'},'RowName',[],'ColumnEditable',false(1,4));
            view.AngleAxes=uiaxes(root,'FontSize',10);hold(view.AngleAxes,'on');grid(view.AngleAxes,'on');
            colors=[.15 .46 .76;.91 .45 .2;.49 .39 .69];view.AngleLines=gobjects(1,3);
            for k=1:3,view.AngleLines(k)=plot(view.AngleAxes,nan,nan,'Color',colors(k,:),'LineWidth',1.2);end
            legend(view.AngleAxes,{'Elbow','Elevation','Lateral plane'},'Location','northwest','Orientation','horizontal');
            ylabel(view.AngleAxes,'Engineering estimate / deg');xlabel(view.AngleAxes,'Device time / s');view.AngleAxes.Toolbar.Visible='off';
            view.Result=uilabel(root,'Text','UI cues and manual stage tags have unvalidated timing. No completed trial. Anatomical metrics require mounting calibration; EMG metrics require valid input and calibration.', ...
                'WordWrap','on','FontSize',11);
            view.refresh();
        end
        function refresh(view)
            s=view.Engine.getStatus();view.State.Text=[s.pose_state '  |  ' s.calibration_message];
            view.State.Tooltip=view.State.Text;
            values=[s.elbow_deg s.elevation_deg s.lateral_plane_deg s.bench_relative_rotation_deg];
            titles={'Elbow flexion / deg','Upper-arm elevation / deg','Lateral plane / deg','Bench relative rotation / deg'};
            if s.preview_only
                values(1:3)=s.preview_angles_deg;
                for k=1:3,titles{k}=[titles{k} ' (preview)'];end
            elseif s.fixture_only
                values(1:3)=s.fixture_angles_deg;
                for k=1:3,titles{k}=[titles{k} ' (fixture)'];end
            end
            if numel(view.Titles)==4,for k=1:4,view.Titles(k).Text=titles{k};end;end
            for k=1:4,view.Values(k).Text=MetricsPanel.number(values(k));end
            view.CalibrationStatus.Text=sprintf('Gyro %d/3 | Accel %d/3',sum(s.gyro_calibrated),sum(s.accelerometer_calibrated));
            view.CalibrationStatus.Tooltip=sprintf('Corrected gyro norm: %.3f / %.3f / %.3f deg/s', ...
                norm(s.corrected_gyro_dps(1,:)),norm(s.corrected_gyro_dps(2,:)),norm(s.corrected_gyro_dps(3,:)));
            rows=cell(6,4);names={'BB','TB','AD','MD','FCR','ECR'};
            for k=1:6,rows(k,:)={sprintf('CH%d / %s',k,names{k}),MetricsPanel.number(s.envelope_uV(k)),MetricsPanel.number(s.normalized(k)),s.emg_state{k}};end
            view.EMGTable.Data=rows;
            p=view.Engine.recentPose(20);
            if ~isempty(p)
                ids=find(p(:,1)>=p(end,1)-20);
                first=13;if s.preview_only,first=18;elseif s.fixture_only,first=21;end
                for k=1:3,set(view.AngleLines(k),'XData',p(ids,1),'YData',p(ids,first+k));end
                right=max(20,p(end,1));xlim(view.AngleAxes,[right-20 right]);
            end
            if s.fixture_only
                view.Result.Text='FIXTURE TEST: real IMUs simulate sternum / upper arm / forearm on the bench. Fixture angles export separately. Participant angle metrics remain unavailable. Verify using a ruler or known 0 / 90 degree positions.';
            elseif s.preview_only
                view.Result.Text='WEAR PREVIEW ONLY: short gyro tracking from an assumed straight-forward pose. Accelerometer bias/scale and absolute heading are unverified. Preview columns export separately; trial ROM and HOLD SD remain unavailable.';
            elseif ~isempty(fieldnames(s.last_trial))
                r=s.last_trial;
                view.Result.Text=sprintf(['Last %s trial | BB onset %s ms | release %s ms | elbow ROM %s deg | HOLD SD %s deg | BB/TB CCI %s\n' ...
                    'Timing is provisional: UI cues / manual stage tags; causal filtering and RMS delay are not removed.'], ...
                    r.type,MetricsPanel.number(r.onset_ms),MetricsPanel.number(r.release_ms),MetricsPanel.number(r.elbow_rom_deg), ...
                    MetricsPanel.number(r.hold_sd_deg),MetricsPanel.number(r.bb_tb_cci));
            else
                view.Result.Text='Formal angle metrics require six-face calibration and Body reference. Wear preview provides a separate 20 s motion check. EMG metrics require valid external input and calibration.';
            end
        end
        function setMounting(view,axes,side)
            for k=1:3,view.AxisMenus(k).Value=axes(k);end
            view.SideMenu.Value=side;view.MountCheck.Value=false;
        end
    end
    methods (Access=private)
        function calibrate(view,kind)
            if strcmp(kind,'gyro'),sensor=1;else,sensor=view.ChannelMenu.Value;end
            face=view.FaceMenu.Value;if strcmp(kind,'face'),sensor=view.SensorMenu.Value;end
            [ok,message]=view.Engine.beginCalibration(kind,sensor,face);
            view.State.Text=message;
            if ~ok,uialert(view.App.Figure,message,'Calibration unavailable');end
        end
        function reference(view,kind)
            axes=[view.AxisMenus(1).Value view.AxisMenus(2).Value view.AxisMenus(3).Value];
            if strcmp(kind,'wear_preview')&&view.MountCheck.Value
                [ok,message]=view.Engine.beginCalibration('wear_reference',axes,view.SideMenu.Value);
            else
                [ok,message]=view.Engine.captureReference(kind,axes,view.SideMenu.Value,view.MountCheck.Value);
            end
            view.State.Text=message;if ~ok,uialert(view.App.Figure,message,'Reference unavailable');end
        end
        function marker(view,kind)
            view.Cue.Text=upper(kind);drawnow;
            try,view.App.markEvent(kind);catch err,uialert(view.App.Figure,err.message,'Marker unavailable');end
        end
        function save(view)
            [name,folder]=uiputfile('*.json','Save calibration','sensor_calibration.json');
            if isequal(name,0),return;end
            view.Engine.saveCalibration(fullfile(folder,name));
        end
        function load(view)
            [name,folder]=uigetfile('*.json','Load calibration for the same IMU order and electrode placement');
            if isequal(name,0),return;end
            try,view.Engine.loadCalibration(fullfile(folder,name));catch err,uialert(view.App.Figure,err.message,'Invalid calibration');end
        end
    end
    methods (Static,Access=private)
        function text=number(value)
            if isfinite(value),text=sprintf('%.2f',value);else,text='--';end
        end
    end
end
